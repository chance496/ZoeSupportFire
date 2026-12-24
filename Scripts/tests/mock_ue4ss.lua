local MockUE4SS = {}

local MISSILE_SHOOT_PATH =
    "/Game/Pal/Blueprint/Weapon/BP_AssaultRifleBase."
    .. "BP_AssaultRifleBase_C:ShootBullet"
local MISSILE_TARGET_PATH =
    "/Game/Pal/Blueprint/Weapon/BP_AssaultRifleBase."
    .. "BP_AssaultRifleBase_C:GetTargetPosition"

local function object(fields)
    local value = fields or {}
    value.valid = true
    function value:IsValid()
        return self.valid == true
    end
    return value
end

local function typed_object(full_name, class_name, fields)
    local value = object(fields)
    local class = object()
    function class:GetFullName()
        return class_name
    end
    function value:GetFullName()
        return full_name
    end
    function value:GetClass()
        return class
    end
    return value
end

local function ufunction_proxy(callback)
    local proxy = object()
    function proxy:type()
        return "UFunction"
    end
    return setmetatable(proxy, {
        __call = function(_, ...)
            return callback(...)
        end,
    })
end

-- A real parameter wrapper has no object vtable: on UE4SS 4.0.0 comparing it
-- with == is a native access violation (live crash 2026-12-23, first re-engage
-- after a salvo). The mock turns that comparison into a Lua error.
local PARAMETER_WRAPPER = {
    __eq = function()
        error("native equality reached a parameter wrapper", 0)
    end,
}

local function wrapped_parameter(value)
    local wrapper = setmetatable(object(), PARAMETER_WRAPPER)
    function wrapper:get()
        return value
    end
    function wrapper:set(next_value)
        value = next_value
        return true
    end
    return wrapper
end

local function null_uobject()
    local value = object()
    value.valid = false
    function value:get()
        error("Tried calling a member function but the UObject instance is nullptr")
    end
    return value
end

function MockUE4SS.new(options)
    local settings = options or {}
    local active_skill_settings = settings.active_skill or {}
    local combat = settings.combat or {}
    local trigger_settings = settings.trigger_audit or {}
    local weapon_settings = settings.weapon or {}
    local state = {
        commands = {},
        delayed = {},
        hooks = {},
        load_map_post_hooks = {},
        load_map_pre_hooks = {},
        hook_registration_counts = {},
        hook_unregistration_counts = {},
        next_handle = 100,
        active_flag = settings.active_flag,
        active_flag_calls = 0,
        actor_lookup_failure = false,
        actor_unwrap_failure = false,
        active_skill_cooldown_restarts = 0,
        active_skill_native_cancel_requests = 0,
        active_skill_native_interrupt_requests = 0,
        active_skill_native_action_sequence = 0,
        active_skill_slot_index = active_skill_settings.slot_index or 1,
        active_skill_waza = active_skill_settings.waza_id or 153,
        add_equip_waza_requests = 0,
        add_equip_waza_direct_requests = 0,
        add_equip_waza_server_requests = 0,
        direct_mastered_waza_writes = 0,
        master_registration_requests = 0,
        on_rep_save_parameter_requests = 0,
        skill_swap_mastered_append_requests = 0,
        skill_swap_refresh_requests = 0,
        skill_swap_boundary_loaded =
            active_skill_settings.skill_swap_boundary_loaded ~= false,
        actor_available = settings.actor_available ~= false,
        party_zoe_available = settings.party_zoe ~= false,
        party_zoe_slot = tonumber(settings.party_zoe_slot) or 0,
        active_party_pal_slot =
            tonumber(combat.active_party_pal_slot) or 1,
        empty_party_slots_native_null =
            settings.empty_party_slots_native_null == true,
        party_slot_null_wrapper_count = 0,
        party_slot_null_wrappers = setmetatable({}, { __mode = "v" }),
        party_slot_unwrap_failure = false,
        handle_identity_failure = false,
        slot_probe_failure = false,
        world_ready = settings.world_ready ~= false,
        target_active = combat.target_active ~= false,
        target_dead = combat.target_dead == true,
        target_enemy = combat.target_enemy ~= false,
        target_friend = combat.target_friend == true,
        target_present = combat.target_present == true,
        route = combat.route,
        route_values = combat.route_values or {},
        route_values_enabled = combat.route_values ~= nil,
        weapon_change_requests = 0,
        weapon_equip_requests = 0,
        weapon_generation_requests = 0,
        weapon_dynamic_refill_completions = 0,
        weapon_dynamic_refill_requests = 0,
        weapon_direct_reload_completions = 0,
        weapon_direct_reload_requests = 0,
        weapon_infinite_write_completions = 0,
        weapon_infinite_write_requests = 0,
        weapon_infinite_write_values = {},
        weapon_reload_completions = 0,
        weapon_reload_requests = 0,
        missile_actual_shots = 0,
        missiles = {},
        missile_cooldown_reset_requests = 0,
        missile_pull_requests = 0,
        missile_release_requests = 0,
        missile_target_positions = {},
        missile_visual_material_sets = 0,
        missile_visual_visibility = {},
        generated_weapon_types = {},
        shooter_firing = trigger_settings.shooter_firing == true,
        shooter_hold = trigger_settings.shooter_hold == true,
        shooter_request_pull = trigger_settings.shooter_request_pull == true,
        shooter_shooting_hold = trigger_settings.shooter_shooting_hold == true,
    }
    state.equip_waza = {}
    for _, value in ipairs(active_skill_settings.equipped_waza or {}) do
        state.equip_waza[#state.equip_waza + 1] = value
    end
    state.mastered_waza = {}
    local mastered_values = active_skill_settings.mastered_waza
    if mastered_values == nil then
        mastered_values = { 153 }
    end
    for _, value in ipairs(mastered_values) do
        state.mastered_waza[#state.mastered_waza + 1] = value
    end
    state.secondary_mastered_waza = {}
    for _, value in ipairs(active_skill_settings.secondary_mastered_waza or {}) do
        state.secondary_mastered_waza[
            #state.secondary_mastered_waza + 1
        ] = value
    end
    if state.active_flag == nil then
        state.active_flag = settings.deployed ~= false
    end

    local holder_class = object({ address = 7001 })
    function holder_class:GetAddress()
        return self.address
    end

    local shooter_class = object({ address = 7002 })
    function shooter_class:GetAddress()
        return self.address
    end

    local function make_weapon(address, weapon_type, identity_mode)
        local full_name = "BP_AssaultRifleBase_C /Mock/Weapon_"
            .. tostring(address)
        local class_name = "BlueprintGeneratedClass "
            .. "/Game/Pal/Blueprint/Weapon/BP_AssaultRifleBase."
            .. "BP_AssaultRifleBase_C"
        if weapon_type == 1 then
            full_name = "BP_ThrowWeapon_FragGrenade_NPC_C /Mock/Weapon_"
                .. tostring(address)
            class_name = "BlueprintGeneratedClass "
                .. "/Game/Pal/Blueprint/Weapon/NPCWeapon/"
                .. "BP_ThrowWeapon_FragGrenade_NPC."
                .. "BP_ThrowWeapon_FragGrenade_NPC_C"
        elseif weapon_type == 14 then
            full_name = "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C /Mock/Weapon_"
                .. tostring(address)
            class_name = "BlueprintGeneratedClass "
                .. "/Game/Mods/ZoeSupportFire/Weapons/"
                .. "ZoeMultiGuidedMissileLauncher/"
                .. "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC."
                .. "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
        elseif weapon_type ~= 3 then
            full_name = "BP_Shotgun_NPC_C /Mock/Weapon_" .. tostring(address)
            class_name = "BlueprintGeneratedClass "
                .. "/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_Shotgun_NPC."
                .. "BP_Shotgun_NPC_C"
        end
        local weapon = typed_object(full_name, class_name, { address = address })
        local visual_mesh = typed_object(
            "SkeletalMeshComponent /Mock/WeaponMesh_" .. tostring(address),
            "Class /Script/Engine.SkeletalMeshComponent",
            { address = address + 100000, materials = {} }
        )
        function visual_mesh:SetMaterial(index, material)
            self.materials[index + 1] = material
            state.missile_visual_material_sets =
                (state.missile_visual_material_sets or 0) + 1
        end
        function visual_mesh:GetMaterial(index)
            return self.materials[index + 1]
        end
        function weapon:GetComponentByClass(class_value)
            if type(class_value) == "table"
                and class_value.zsf_skeletal_mesh_component == true
            then
                return visual_mesh
            end
            return nil
        end
        weapon.bHidden = false
        local weapon_root = object({ address = address + 200000 })
        function weapon_root:GetAttachSocketName()
            local socket = object({ text = "Socket_Weapon_R" })
            function socket:ToString()
                return self.text
            end
            return socket
        end
        function weapon:K2_GetRootComponent()
            return weapon_root
        end
        function weapon:SetActorHiddenInGame(hidden)
            self.bHidden = hidden == true
            state.missile_visual_visibility[#state.missile_visual_visibility + 1] =
                self.bHidden
        end
        state.weapons = state.weapons or {}
        state.weapons[#state.weapons + 1] = weapon
        function weapon:GetOwner()
            return state.zoe_actor
        end
        function weapon:K2_DestroyActor()
            assert(self.destroyed ~= true, "a weapon is destroyed twice")
            self.destroyed = true
            self.valid = false
        end
        weapon.visual_mesh = visual_mesh
        weapon.IsOverrideTargetRayCastMaxDegree = false
        weapon.OverrideTargetRayCastMaxDegree = 3.0
        weapon.RecoilPitchTotalMax = 8.0
        weapon.RecoilPowerRate = 1.0
        weapon.RecoilYawRange = 4.0
        local infinite_magazine_value = weapon_type == 14
            or weapon_settings.infinity_magazine == true
        if weapon_type == 14 then
            weapon.remaining_bullets = weapon_settings.rocket_initial_bullets
                or 4
            weapon.IsRequiredBullet = false
            weapon.IsCoolTime =
                weapon_settings.missile_initial_cool_time == true
            weapon.bSalvoActive_Zoe = false
            weapon.SalvoRemaining_Zoe = 0
            weapon.SalvoShotsFired_Zoe = 0
            weapon.bSalvoAwaitingShot_Zoe = false
            weapon.bSalvoFailed_Zoe = false
        elseif weapon_type == 3 then
            weapon.remaining_bullets = 30
        else
            weapon.remaining_bullets = 1
        end
        if identity_mode == "missing_full_name" then
            function weapon:GetFullName()
                return nil
            end
        elseif identity_mode == "missing_class_name" then
            local class_object = weapon:GetClass()
            function class_object:GetFullName()
                return nil
            end
        end
        function weapon:GetAddress()
            return self.address
        end
        function weapon:GetRemainBulletCount()
            return self.remaining_bullets
        end
        function weapon:GetInventoryBulletCount()
            return weapon_settings.inventory_bullets or 0
        end
        function weapon:GetMagazineSize()
            if weapon_type == 14 then
                return weapon_settings.magazine_size or 4
            end
            return weapon_settings.magazine_size or 1
        end
        function weapon:IsEmptyMagazine()
            return self.remaining_bullets <= 0
        end
        function weapon:IsCoolDown()
            return weapon_settings.cool_down == true
        end
        function weapon:GetRemainingCoolDownTime()
            return weapon_settings.cool_down_remaining or 0.0
        end
        if weapon_type == 14 then
            function weapon:ResetCoolTime()
                state.missile_cooldown_reset_requests =
                    state.missile_cooldown_reset_requests + 1
                self.IsCoolTime = false
                return true
            end
            function weapon:OnReleaseTrigger()
                state.missile_release_requests =
                    state.missile_release_requests + 1
            end
            function weapon:OnPullTrigger()
                state.missile_pull_requests =
                    state.missile_pull_requests + 1
                local pull = state.missile_pull_requests
                local sequence =
                    weapon_settings.missile_pull_shot_sequence
                        or weapon_settings.missile_shot_sequence
                local should_shoot =
                    weapon_settings.missile_auto_shot ~= false
                        and self.IsCoolTime ~= true
                if type(sequence) == "table" then
                    should_shoot = sequence[pull] == true
                        and self.IsCoolTime ~= true
                end
                if should_shoot then
                    -- The cooked child owns exactly one inherited parent call.
                    -- A successful parent shot enters cool time until Lua resets
                    -- it before the next independently scheduled pulse.
                    self.IsCoolTime = true
                    local shoot_hook = state.hooks[MISSILE_SHOOT_PATH]
                    if shoot_hook ~= nil and shoot_hook.before ~= nil then
                        shoot_hook.before(wrapped_parameter(self))
                    end
                    local target_output = wrapped_parameter({
                        X = -2100.0,
                        Y = -1200.0,
                        Z = -500.0,
                    })
                    local target_hook = state.hooks[MISSILE_TARGET_PATH]
                    if target_hook ~= nil and target_hook.after ~= nil then
                        target_hook.after(
                            wrapped_parameter(self),
                            target_output
                        )
                    end
                    local target_position = target_output:get()
                    state.missile_target_positions[
                        #state.missile_target_positions + 1
                    ] = {
                        X = target_position.X,
                        Y = target_position.Y,
                        Z = target_position.Z,
                    }
                    state.missile_actual_shots =
                        state.missile_actual_shots + 1
                    local missile = object({
                        address = 91000 + state.missile_actual_shots,
                        WeaponDamage = 500,
                    })
                    function missile:SetWeaponDamage(damage)
                        self.WeaponDamage = damage
                    end
                    state.missiles[#state.missiles + 1] = missile
                    -- 실게임처럼 발마다 OnShootBullet 경계가 발화하되,
                    -- 관측자가 없는 구성(경계 미등록)도 허용한다.
                    local shoot_boundary = state.hooks[
                        "/Script/Pal.PalShooterComponent:OnShootBullet"
                    ]
                    if shoot_boundary ~= nil
                        and shoot_boundary.after ~= nil
                    then
                        state:invoke_hook(
                            "/Script/Pal.PalShooterComponent:OnShootBullet",
                            "after",
                            state.objects.shooter
                        )
                    end
                    if shoot_hook ~= nil and shoot_hook.after ~= nil then
                        shoot_hook.after(wrapped_parameter(self))
                    end
                end
                return true
            end
        end
        local dynamic_data = object({ address = address + 50000 })
        function dynamic_data:SetBulletsNum(bullets)
            state.weapon_dynamic_refill_requests =
                state.weapon_dynamic_refill_requests + 1
            if weapon_settings.dynamic_refill_throws == true then
                error("mock SetBulletsNum failure")
            end
            if weapon_settings.dynamic_refill_updates_ammo ~= false then
                weapon.remaining_bullets = bullets
                state.weapon_dynamic_refill_completions =
                    state.weapon_dynamic_refill_completions + 1
            end
        end
        function weapon:TryGetDynamicWeaponData()
            if weapon_settings.dynamic_data_missing == true then
                return nil
            end
            return dynamic_data
        end
        function weapon:ReloadBullets()
            state.weapon_direct_reload_requests =
                state.weapon_direct_reload_requests + 1
            if weapon_settings.reload_throws == true then
                error("mock ReloadBullets failure")
            end
            if weapon_settings.reload_returns_false == true then
                return false
            end
            if weapon_settings.reload_updates_ammo ~= false then
                self.remaining_bullets = weapon_settings.reload_bullets or 1
                state.weapon_direct_reload_completions =
                    state.weapon_direct_reload_completions + 1
            end
            return true
        end
        if identity_mode ~= "missing" then
            weapon.WeaponType = identity_mode == "unknown"
                and "MockUnknownWeaponType" or weapon_type
        end
        setmetatable(weapon, {
            __index = function(_, key)
                if key == "IsInfinityMagazine" then
                    return infinite_magazine_value
                end
                return nil
            end,
            __newindex = function(target, key, value)
                if key ~= "IsInfinityMagazine" then
                    rawset(target, key, value)
                    return
                end
                state.weapon_infinite_write_requests =
                    state.weapon_infinite_write_requests + 1
                state.weapon_infinite_write_values[
                    #state.weapon_infinite_write_values + 1
                ] = value
                local mode = weapon_settings.infinity_property_mode
                local enabling = value == true
                if mode == "throws"
                    or (mode == "throws_enable" and enabling)
                    or (mode == "throws_restore" and not enabling)
                then
                    error("mock IsInfinityMagazine write failure")
                end
                if mode == "ignored"
                    or (mode == "ignored_enable" and enabling)
                    or (mode == "ignored_restore" and not enabling)
                then
                    return
                end
                infinite_magazine_value = value
                state.weapon_infinite_write_completions =
                    state.weapon_infinite_write_completions + 1
            end,
        })
        return weapon
    end

    local initial_weapon = nil
    if weapon_settings.generator_weapon ~= nil then
        local initial_type = weapon_settings.generator_weapon_type or 3
        initial_weapon = make_weapon(
            weapon_settings.generator_weapon_address or 9301,
            initial_type,
            weapon_settings.generator_identity_mode
        )
    end
    state.generator_weapon = initial_weapon
    state.shooter_weapon = weapon_settings.shooter_weapon == "generator"
        and initial_weapon or nil

    local shooter = typed_object(
        "PalShooterComponent /Mock/ZoeShooter",
        "Class /Script/Pal.PalShooterComponent",
        { address = 9401 }
    )
    function shooter:GetAddress()
        return self.address
    end
    shooter.bIsShooting = state.shooter_firing
    shooter.bIsRequestPullTrigger = state.shooter_request_pull
    shooter.bIsHoldTrigger = state.shooter_hold
    shooter.bIsShootingHold = state.shooter_shooting_hold
    shooter.CurrentBulletBlurRate = 1.0
    shooter.ChangeWeaponInterpTime =
        weapon_settings.change_weapon_interp_time or 0.2
    shooter.ElapsedTimeSinceWeaponChange =
        weapon_settings.elapsed_time_since_weapon_change or 1.0
    state.weapon_change_animation_weight =
        weapon_settings.weapon_change_animation_weight or 1.0
    shooter.IsUseBlurUpdate = true
    shooter.RapidFireBlur = 1.0
    function shooter:GetChangeWeaponAnimationWeight()
        if weapon_settings.weapon_change_weight_throws == true then
            error("mock GetChangeWeaponAnimationWeight failure")
        end
        return state.weapon_change_animation_weight
    end
    if weapon_settings.shooter_route ~= "missing" then
        function shooter:GetHasWeapon()
            if weapon_settings.shooter_route == "throws" then
                error("mock GetHasWeapon failure")
            end
            if weapon_settings.shooter_route == "throws_when_absent"
                and state.shooter_weapon == nil
            then
                error("mock GetHasWeapon absent boundary")
            end
            return state.shooter_weapon
        end
    end
    if weapon_settings.shooter_member_route == true then
        shooter.HasWeapon = state.shooter_weapon
    elseif weapon_settings.shooter_member_unavailable == true then
        shooter.HasWeapon = {}
    end
    local function apply_weapon_change_evidence(weapon_value)
        local evidence_by_type =
            weapon_settings.weapon_change_evidence_by_type or {}
        local evidence = evidence_by_type[weapon_value.WeaponType]
        if type(evidence) == "table" then
            shooter.ElapsedTimeSinceWeaponChange = evidence.elapsed or 0.0
            shooter.ChangeWeaponInterpTime = evidence.interp or 0.2
            state.weapon_change_animation_weight = evidence.weight or 0.0
        end
    end
    function shooter:ChangeWeapon(weapon_value, skip_check)
        state.weapon_change_requests = state.weapon_change_requests + 1
        state.last_change_weapon = weapon_value
        state.last_change_skip_check = skip_check
        if weapon_settings.change_throws == true then
            error("mock ChangeWeapon failure")
        end
        apply_weapon_change_evidence(weapon_value)
        if weapon_settings.change_updates_reference ~= false then
            state.shooter_weapon = weapon_value
            if weapon_settings.shooter_member_route == true then
                self.HasWeapon = weapon_value
            end
        end
    end

    local generator = typed_object(
        "PalNPCWeaponGenerator /Mock/ZoeWeaponGenerator",
        "Class /Script/Pal.PalNPCWeaponGenerator",
        { address = 9501 }
    )
    function generator:GetAddress()
        return self.address
    end
    generator.WeaponActorBP = initial_weapon
    state.generated_weapon_serial = 0
    function generator:GenerateWeapn(weapon_type, default_equip)
        state.weapon_generation_requests = state.weapon_generation_requests + 1
        state.last_generated_weapon_type = weapon_type
        state.generated_weapon_types[#state.generated_weapon_types + 1] =
            weapon_type
        state.last_generated_default_equip = default_equip
        if weapon_settings.generation_throws == true then
            error("mock GenerateWeapn failure")
        end
        if weapon_settings.generate_immediately == true then
            state.generated_weapon_serial = state.generated_weapon_serial + 1
            local generated_type = weapon_settings.generated_weapon_type
                or weapon_type
            local generated = make_weapon(
                (weapon_settings.generated_weapon_address or 9302)
                    + state.generated_weapon_serial - 1,
                generated_type,
                weapon_settings.generated_identity_mode
            )
            state.generator_weapon = generated
            self.WeaponActorBP = generated
            if (default_equip == true
                    and weapon_settings.generation_auto_equips == true)
                or weapon_settings.generation_native_equips == true
            then
                -- generation_native_equips: 실게임의 네이티브 기본
                -- 장착(원장 08-18: 명시 디스패치 0회로도 재생성 무기가
                -- 장착됨)을 모사한다.
                state.shooter_weapon = generated
                apply_weapon_change_evidence(generated)
                if weapon_settings.shooter_member_route == true then
                    shooter.HasWeapon = generated
                end
            end
        end
    end
    function generator:EquipWeapon()
        state.weapon_equip_requests = state.weapon_equip_requests + 1
        if weapon_settings.equip_throws == true then
            error("mock EquipWeapon failure")
        end
        if weapon_settings.equip_updates_reference == true then
            state.shooter_weapon = state.generator_weapon
            apply_weapon_change_evidence(state.shooter_weapon)
            if weapon_settings.shooter_member_route == true then
                shooter.HasWeapon = state.shooter_weapon
            end
        end
    end

    local character_id = object()
    function character_id:ToString()
        return settings.character_id or "GrassBoss"
    end

    local active_flag_member = settings.active_flag_member or "function"
    local function make_actor(address)
        local actor = typed_object(
            "BP_NPC_GrassBoss_C /Mock/Zoe_" .. tostring(address),
            "BlueprintGeneratedClass /Mock/BP_NPC_GrassBoss_C",
            { address = address }
        )
        function actor:GetAddress()
            return self.address
        end

        local function read_active_flag()
            state.active_flag_calls = state.active_flag_calls + 1
            if active_flag_member == "throws" then
                error("mock GetActiveActorFlag dispatch failure")
            elseif active_flag_member == "nil_return" then
                return nil
            elseif active_flag_member == "nonboolean" then
                return "active"
            end
            return state.active_flag
        end

        if active_flag_member == "function"
            or active_flag_member == "throws"
            or active_flag_member == "nil_return"
            or active_flag_member == "nonboolean"
        then
            function actor:GetActiveActorFlag()
                return read_active_flag()
            end
        elseif active_flag_member == "callable_table" then
            actor.GetActiveActorFlag = ufunction_proxy(function()
                return read_active_flag()
            end)
        elseif active_flag_member == "noncallable" then
            actor.GetActiveActorFlag = {}
        elseif active_flag_member ~= "missing" then
            error("unsupported mock active_flag_member: " .. active_flag_member)
        end
        function actor:GetController()
            return state.zoe_controller
        end
        -- 자동 미사일 거리 게이트가 읽는 교전 거리(cm). 기본 20m 는 게이트
        -- 한도(80m) 안의 평범한 교전 거리다.
        function actor:GetDistanceTo(_target)
            return state.zoe_target_distance_cm or 2000
        end
        function actor:GetComponentByClass(class_value)
            if class_value == shooter_class
                and weapon_settings.shooter_missing ~= true
            then
                return shooter
            end
            return nil
        end
        if weapon_settings.generator_missing ~= true then
            actor.WeaponGenerator = generator
        end
        return actor
    end
    local actor = make_actor(settings.actor_address or 9001)
    state.zoe_actor = actor

    local parameter = object({ address = 8201 })
    function parameter:GetAddress()
        return self.address
    end
    function parameter:GetCharacterID()
        return character_id
    end
    if settings.lifecycle_hook_loaded == true then
        function parameter:GetIndividualParameter()
            return self
        end
        function actor:GetCharacterParameterComponent()
            return parameter
        end
    end
    function parameter:GetLevel()
        return active_skill_settings.level or 39
    end
    local equip_waza = object()
    function equip_waza:GetArrayNum()
        return #state.equip_waza
    end
    function equip_waza:ForEach(callback)
        for index, value in ipairs(state.equip_waza) do
            callback(index - 1, wrapped_parameter(value))
        end
    end
    function parameter:GetEquipWaza()
        if active_skill_settings.equip_waza_return == "lua_table" then
            local values = {}
            for index, value in ipairs(state.equip_waza) do
                values[index] = value
            end
            return values
        end
        if active_skill_settings.equip_waza_return == "direct" then
            return equip_waza
        end
        return wrapped_parameter(equip_waza)
    end
    local mastered_waza = object()
    function mastered_waza:GetArrayNum()
        return #state.mastered_waza
    end
    function mastered_waza:ForEach(callback)
        for index, value in ipairs(state.mastered_waza) do
            callback(index - 1, wrapped_parameter(value))
        end
    end
    function parameter:GetMasteredWaza()
        if active_skill_settings.mastered_waza_return == "lua_table" then
            local values = {}
            for index, value in ipairs(state.mastered_waza) do
                values[index] = value
            end
            return values
        end
        if active_skill_settings.mastered_waza_return == "direct" then
            return mastered_waza
        end
        return wrapped_parameter(mastered_waza)
    end
    setmetatable(mastered_waza, {
        __newindex = function(_, index, value)
            state.direct_mastered_waza_writes =
                state.direct_mastered_waza_writes + 1
            if index ~= #state.mastered_waza + 1 or value ~= 153 then
                error("mock MasteredWaza append argument mismatch")
            end
            state.mastered_waza[index] =
                active_skill_settings.master_write_observable ~= false
                and value or 0
        end,
    })
    parameter.SaveParameter = object({ MasteredWaza = mastered_waza })
    function parameter:OnRep_SaveParameter()
        state.on_rep_save_parameter_requests =
            state.on_rep_save_parameter_requests + 1
        if active_skill_settings.on_rep_throws == true then
            error("mock OnRep_SaveParameter failure")
        end
    end
    function parameter:AddEquipWaza(value)
        state.add_equip_waza_requests = state.add_equip_waza_requests + 1
        state.add_equip_waza_direct_requests =
            state.add_equip_waza_direct_requests + 1
        if active_skill_settings.add_throws == true then
            error("mock AddEquipWaza failure")
        end
        if active_skill_settings.add_observable ~= false then
            for _, equipped in ipairs(state.equip_waza) do
                if equipped == value then
                    return
                end
            end
            state.equip_waza[#state.equip_waza + 1] = value
        end
    end

    local active_skill_slots = object()
    function active_skill_slots:GetWazaType(slot_index)
        if slot_index == state.active_skill_slot_index then
            return state.active_skill_waza
        end
        return 0
    end
    function active_skill_slots:RestartCoolTime(slot_index)
        if active_skill_settings.cooldown_throws == true then
            error("mock RestartCoolTime failure")
        end
        if slot_index == state.active_skill_slot_index then
            state.active_skill_cooldown_restarts =
                state.active_skill_cooldown_restarts + 1
        end
    end
    function active_skill_slots:GetCoolTime(slot_index)
        if active_skill_settings.cooldown_unobservable == true then
            return 0
        end
        if slot_index == state.active_skill_slot_index
            and state.active_skill_cooldown_restarts > 0
        then
            return 10
        end
        return 0
    end
    local zoe_combat_action = typed_object(
        "PalAIActionCombatBase /Mock/ZoeCombat",
        "Class /Script/Pal.PalAIActionCombatBase",
        {}
    )
    zoe_combat_action.NextIsWaza = true
    zoe_combat_action.NextWazaSlotIndex = state.active_skill_slot_index
    zoe_combat_action.SelfActor = actor
    zoe_combat_action.bInterruptSkill = false
    zoe_combat_action.InterruptSkillSlotID = 0
    function zoe_combat_action:GetSkillSlotRef()
        return active_skill_slots
    end
    function zoe_combat_action:GetAddress()
        return 8501
    end

    local native_action_before = typed_object(
        "PalActionBase /Mock/NativeActionBefore",
        "Class /Script/Pal.PalActionBase",
        { address = 8502 }
    )
    function native_action_before:GetAddress()
        return self.address
    end
    local current_native_action = native_action_before
    local native_action_component = object({ address = 8503 })
    function native_action_component:GetAddress()
        return self.address
    end
    function native_action_component:GetCurrentAction()
        return current_native_action
    end
    function native_action_component:CancelQueuedWazaActions_ToALL()
        state.active_skill_native_cancel_requests =
            state.active_skill_native_cancel_requests + 1
        if active_skill_settings.native_queue_cancel_throws == true then
            error("mock queued Waza cancellation failure")
        end
        if active_skill_settings.native_cancel_observable ~= false then
            current_native_action = nil
        end
    end
    function zoe_combat_action:InterruptAction(slot_index)
        state.active_skill_native_interrupt_requests =
            state.active_skill_native_interrupt_requests + 1
        if active_skill_settings.native_cancel_throws == true then
            error("mock native Waza interrupt failure")
        end
        if active_skill_settings.native_cancel_observable ~= false then
            self.bInterruptSkill = true
            self.InterruptSkillSlotID = slot_index
        end
    end
    function zoe_combat_action:GetActionComponent()
        return native_action_component
    end
    function zoe_combat_action:GetActorActionComponentRef()
        return native_action_component
    end

    local handle = object({ address = 8001 })
    local instance_id = { mock_instance_id = "zoe" }
    local secondary_instance_id = { mock_instance_id = "zoe_secondary" }
    function handle:GetAddress()
        return self.address
    end
    function handle:GetIndividualID()
        return instance_id
    end
    local network_individual = object({ address = 8101 })
    function network_individual:NotifyAddedMasteredWaza_ToAll(id, waza)
        state.master_registration_requests =
            state.master_registration_requests + 1
        if active_skill_settings.master_registration_throws == true then
            error("mock NotifyAddedMasteredWaza_ToAll failure")
        end
        if (id ~= instance_id and id ~= secondary_instance_id)
            or waza ~= 153
        then
            error("mock mastered-waza registration argument mismatch")
        end
    end
    function handle:TryGetIndividualParameter()
        if state.handle_identity_failure == true then
            error("mock transient handle identity failure")
        end
        return parameter
    end
    function handle:TryGetIndividualActor()
        if state.actor_lookup_failure == true then
            error("mock transient actor lookup failure")
        end
        if state.actor_unwrap_failure == true then
            local wrapper = object()
            wrapper.valid = false
            function wrapper:get()
                error("mock transient actor unwrap failure")
            end
            return wrapper
        end
        if state.actor_available == false then
            return nil
        end
        return state.objects.actor
    end

    local secondary_parameter = object({ address = 8202 })
    function secondary_parameter:GetAddress()
        return self.address
    end
    function secondary_parameter:GetCharacterID()
        return character_id
    end
    function secondary_parameter:GetLevel()
        return active_skill_settings.secondary_level or 40
    end
    local secondary_mastered_waza = object()
    function secondary_mastered_waza:GetArrayNum()
        return #state.secondary_mastered_waza
    end
    function secondary_mastered_waza:ForEach(callback)
        for index, value in ipairs(state.secondary_mastered_waza) do
            callback(index - 1, wrapped_parameter(value))
        end
    end
    function secondary_parameter:GetMasteredWaza()
        return wrapped_parameter(secondary_mastered_waza)
    end
    setmetatable(secondary_mastered_waza, {
        __newindex = function(_, index, value)
            state.direct_mastered_waza_writes =
                state.direct_mastered_waza_writes + 1
            if index ~= #state.secondary_mastered_waza + 1
                or value ~= 153
            then
                error("mock secondary MasteredWaza append argument mismatch")
            end
            state.secondary_mastered_waza[index] = value
        end,
    })
    secondary_parameter.SaveParameter = object({
        MasteredWaza = secondary_mastered_waza,
    })
    local secondary_actor = make_actor(
        active_skill_settings.secondary_actor_address or 9002
    )
    local secondary_default_active = active_skill_settings.secondary_active_flag
    function secondary_actor:GetActiveActorFlag()
        if secondary_default_active ~= nil then
            return secondary_default_active
        end
        return state.active_flag
    end
    local secondary_handle = object({ address = 8003 })
    function secondary_handle:GetAddress()
        return self.address
    end
    function secondary_handle:GetIndividualID()
        return secondary_instance_id
    end
    function secondary_handle:TryGetIndividualParameter()
        return secondary_parameter
    end
    function secondary_handle:TryGetIndividualActor()
        return secondary_actor
    end

    local holder = object()
    function holder:GetOtomoIndividualHandle(slot_index)
        if state.slot_probe_failure == true then
            error("mock transient party slot failure")
        end
        if slot_index == state.party_zoe_slot
            and state.party_zoe_available == true
        then
            return handle
        end
        if slot_index == state.active_party_pal_slot
            and state.active_party_handle ~= nil
        then
            return state.active_party_handle
        end
        if slot_index == 2 and active_skill_settings.additional_party_zoe == true then
            return secondary_handle
        end
        if state.party_slot_unwrap_failure == true and slot_index == 1 then
            local wrapper = object()
            wrapper.valid = false
            function wrapper:get()
                error("mock transient party handle unwrap failure")
            end
            return wrapper
        end
        if state.empty_party_slots_native_null == true then
            local wrapper = null_uobject()
            state.party_slot_null_wrapper_count =
                state.party_slot_null_wrapper_count + 1
            state.party_slot_null_wrappers[
                state.party_slot_null_wrapper_count
            ] = wrapper
            return wrapper
        end
        return nil
    end
    if settings.spawned_actor_route == true then
        function holder:TryGetSpawnedOtomo()
            local spawned_actor = nil
            if state.spawned_actor_available == false then
                if settings.spawned_actor_null_uobject == true then
                    return null_uobject()
                end
                spawned_actor = nil
            elseif state.spawned_actor == "secondary" then
                spawned_actor = secondary_actor
            elseif state.spawned_actor == "other" then
                spawned_actor = state.objects.active_party_actor
            else
                spawned_actor = state.objects.actor
            end
            if settings.spawned_actor_wrapped == true then
                local wrapper = object()
                wrapper.valid = false
                function wrapper:get()
                    return spawned_actor
                end
                return wrapper
            end
            return spawned_actor
        end
    end
    if settings.spawned_handle_route == true then
        function holder:TryGetSpawnedOtomoHandle()
            if state.spawned_handle_available == false then
                return nil
            end
            if state.spawned_handle == "secondary" then
                return secondary_handle
            end
            if state.spawned_handle == "other" then
                return state.active_party_handle
            end
            return handle
        end
    end
    local controller = typed_object(
        "PalPlayerController /Mock/PlayerController",
        "Class /Script/Pal.PalPlayerController",
        { address = 6001 }
    )
    function controller:GetAddress()
        return self.address
    end
    function controller:GetComponentByClass(class_value)
        if class_value == holder_class then
            return holder
        end
        return nil
    end
    function controller:AddEquipWaza_ToServer(target_instance_id, value)
        state.add_equip_waza_requests = state.add_equip_waza_requests + 1
        state.add_equip_waza_server_requests =
            state.add_equip_waza_server_requests + 1
        if target_instance_id ~= instance_id then
            error("mock Zoe instance ID mismatch")
        end
        if active_skill_settings.add_throws == true then
            error("mock AddEquipWaza_ToServer failure")
        end
        if active_skill_settings.add_observable ~= false then
            for _, equipped in ipairs(state.equip_waza) do
                if equipped == value then
                    return
                end
            end
            state.equip_waza[#state.equip_waza + 1] = value
        end
    end

    local invalid_controller = typed_object(
        "PalPlayerController /Mock/InvalidController",
        "Class /Script/Pal.PalPlayerController",
        { address = 6002 }
    )
    invalid_controller.valid = false

    local game_state = typed_object(
        "PalGameStateInGame /Mock/GameStateInGame",
        "Class /Script/Pal.PalGameStateInGame",
        { address = 7001 }
    )

    local trainer = typed_object(
        "PalPlayerCharacter /Mock/PlayerCharacter",
        "Class /Script/Pal.PalPlayerCharacter",
        { address = 5001 }
    )
    function trainer:GetAddress()
        return self.address
    end
    -- 실제 엔진에서는 월드가 해체되면 플레이어 폰도 pending-kill 로
    -- 무효가 된다. world_ready 를 폰 유효성에 반영해야 관찰자가 캐시한
    -- 참조가 월드 수명을 넘겨 살아남는 시나리오를 mock 이 감출 수 없다.
    function trainer:IsValid()
        return self.valid == true and state.world_ready == true
    end

    local controller_member = settings.controller_member or "function"
    local controller_return = controller
    if controller_member == "nil_return" then
        controller_return = nil
    elseif controller_member == "invalid_return" then
        controller_return = invalid_controller
    end
    state.controller_return = controller_return
    if controller_member == "function"
        or controller_member == "nil_return"
        or controller_member == "invalid_return"
    then
        function trainer:GetController()
            return state.controller_return
        end
    elseif controller_member == "callable_table" then
        trainer.GetController = ufunction_proxy(function()
            return state.controller_return
        end)
    elseif controller_member == "noncallable" then
        trainer.GetController = {}
    elseif controller_member ~= "missing" then
        error("unsupported mock controller_member: " .. controller_member)
    end
    if settings.lifecycle_hook_loaded == true then
        function holder:TryGetOwnerControlledCharacter()
            return trainer
        end
    end

    local function evidence(mode, value, label)
        if mode == "throws" then
            error("mock " .. label .. " dispatch failure")
        elseif mode == "nil_return" then
            return nil
        elseif mode == "nonboolean" then
            return label
        end
        return value
    end

    state.target_address = combat.target_address or 9101
    state.target_address_reads = 0
    state.target_address_change_at = combat.target_address_change_at
    state.target_address_changed = combat.target_address_changed or 9102
    local target_parameter = object()
    local dead_mode = combat.dead_mode or "function"
    if dead_mode ~= "missing" then
        function target_parameter:IsDead()
            return evidence(dead_mode, state.target_dead, "dead")
        end
    end

    local target = typed_object(
        "PalCharacter /Mock/Target",
        "Class /Script/Pal.PalCharacter",
        {}
    )
    function target:GetAddress()
        state.target_address_reads = state.target_address_reads + 1
        if state.target_address_change_at ~= nil
            and state.target_address_reads >= state.target_address_change_at
        then
            return state.target_address_changed
        end
        return state.target_address
    end
    local target_active_mode = combat.active_mode or "function"
    if target_active_mode ~= "missing" then
        function target:GetActiveActorFlag()
            return evidence(
                target_active_mode,
                state.target_active,
                "active"
            )
        end
    end
    local parameter_mode = combat.parameter_mode or "function"
    if parameter_mode ~= "missing" then
        function target:GetCharacterParameterComponent()
            if parameter_mode == "throws" then
                error("mock parameter dispatch failure")
            elseif parameter_mode == "nil_return" then
                return nil
            elseif parameter_mode == "component_missing" then
                return nil
            end
            return target_parameter
        end
    end

    local parameter_component_class = object()
    function parameter_component_class:GetAddress()
        return 7301
    end
    function target:GetComponentByClass(class_value)
        if class_value == parameter_component_class
            and parameter_mode ~= "component_missing"
        then
            return target_parameter
        end
        return nil
    end
    if active_skill_settings.selected_target ~= false then
        zoe_combat_action.TargetActor = target
    end

    local utility = object()
    local friend_mode = combat.friend_mode or "function"
    local enemy_mode = combat.enemy_mode or "function"
    if friend_mode ~= "missing" then
        function utility:IsFriend()
            return evidence(friend_mode, state.target_friend, "friend")
        end
    end
    if enemy_mode ~= "missing" then
        function utility:IsEnemy()
            return evidence(enemy_mode, state.target_enemy, "enemy")
        end
    end
    local utility_class = object()
    function utility_class:GetCDO()
        return utility
    end

    local candidate_sources = combat.candidate_sources or {}
    local unstable_target = object()
    local owner_actions = {}
    local owner_controllers = {}

    local function configured_route_value(source, route)
        if state.route_values_enabled == true then
            local routes = state.route_values[source] or {}
            local configured = routes[route]
            if configured == true or configured == "target" then
                return target
            elseif configured == "unstable" then
                return unstable_target
            elseif configured == false or configured == "none" then
                return nil
            elseif configured ~= nil then
                return configured
            end
            return nil
        end
        if state.target_present ~= true or candidate_sources[source] ~= true then
            return nil
        end
        if route == "current_action.TargetActor"
            and (state.route == nil or state.route == "target_member")
        then
            return target
        end
        if route == "current_action.FindTrainerKillEnemy"
            and state.route == "trainer_enemy"
        then
            return target
        end
        if route == "current_action.CombatModule.GetTargetActor"
            and state.route == "combat_module"
        then
            return target
        end
        return nil
    end

    local function make_action(source, action_route)
        local action = typed_object(
            "PalAIAction /Mock/" .. source .. "/" .. action_route,
            "Class /Script/Pal.PalAIActionBase",
            {}
        )
        action.TargetActor = nil
        function action:FindTrainerKillEnemy()
            return configured_route_value(
                source,
                action_route .. ".FindTrainerKillEnemy"
            )
        end
        local combat_module = object()
        function combat_module:GetTargetActor()
            return configured_route_value(
                source,
                action_route .. ".CombatModule.GetTargetActor"
            )
        end
        action.CombatModule = combat_module
        return action
    end

    local function make_action_component(source)
        local current = make_action(source, "current_action")
        local top = make_action(source, "top_action")
        local component = object()
        function component:GetCurrentAction_BP()
            return current
        end
        function component:GetCurrentTopParentAction_BP()
            return top
        end
        function component:AllCancelAction_Logic_HardScript_Reaction(
            instigator
        )
            state.ai_all_cancel_requests =
                (state.ai_all_cancel_requests or 0) + 1
            state.last_ai_all_cancel_instigator = instigator
        end
        component.tick_enabled = true
        component.PrimaryComponentTick = { bCanEverTick = true }
        function component:IsComponentTickEnabled()
            return self.tick_enabled
        end
        -- As in the engine: a component that may not tick at all cannot be switched on or off.
        function component:SetComponentTickEnabled(value)
            if self.PrimaryComponentTick.bCanEverTick then
                self.tick_enabled = value
            end
        end
        owner_actions[source] = {
            current_action = current,
            top_action = top,
        }
        return component
    end

    local trainer_action_component = make_action_component("trainer")
    local zoe_action_component = make_action_component("zoe_native_action")
    local active_action_component = make_action_component("active_party_pal")
    function controller:GetAIActionComponent()
        return trainer_action_component
    end
    controller.R1AttackTarget = nil
    owner_controllers.trainer = controller

    local zoe_controller = object({ address = 6201 })
    function zoe_controller:GetAddress()
        return self.address
    end
    function zoe_controller:GetAIActionComponent()
        return zoe_action_component
    end
    zoe_controller.ActionsComp = zoe_action_component
    zoe_controller.R1AttackTarget = nil
    state.zoe_controller = zoe_controller
    owner_controllers.zoe_native_action = zoe_controller

    local active_party_actor = typed_object(
        "PalCharacter /Mock/ActivePartyPal",
        "Class /Script/Pal.PalCharacter",
        { address = 9201 }
    )
    function active_party_actor:GetAddress()
        return self.address
    end
    function active_party_actor:GetActiveActorFlag()
        return true
    end
    local active_controller = object({ address = 6202 })
    function active_controller:GetAddress()
        return self.address
    end
    function active_controller:GetAIActionComponent()
        return active_action_component
    end
    active_controller.R1AttackTarget = nil
    owner_controllers.active_party_pal = active_controller
    function active_party_actor:GetController()
        return active_controller
    end

    if combat.include_active_party_pal == true then
        local active_character_id = object()
        function active_character_id:ToString()
            return "SheepBall"
        end
        local active_parameter = object()
        function active_parameter:GetCharacterID()
            return active_character_id
        end
        local active_handle = object({ address = 8002 })
        function active_handle:GetAddress()
            return self.address
        end
        function active_handle:TryGetIndividualParameter()
            return active_parameter
        end
        function active_handle:TryGetIndividualActor()
            return active_party_actor
        end
        state.active_party_handle = active_handle
    end

    function state:update_target_routes()
        for source, actions in pairs(owner_actions) do
            for _, action_route in ipairs({ "current_action", "top_action" }) do
                actions[action_route].TargetActor = configured_route_value(
                    source,
                    action_route .. ".TargetActor"
                )
            end
            owner_controllers[source].R1AttackTarget = configured_route_value(
                source,
                "controller.R1AttackTarget"
            )
        end
    end
    state:update_target_routes()

    state.objects = {
        active_party_actor = active_party_actor,
        active_party_controller = active_controller,
        actor = actor,
        secondary_actor = secondary_actor,
        controller = controller,
        game_state = game_state,
        generator = generator,
        handle = handle,
        holder = holder,
        invalid_controller = invalid_controller,
        pal_utility = utility,
        pal_utility_class = utility_class,
        parameter = parameter,
        parameter_component = target_parameter,
        parameter_component_class = parameter_component_class,
        target = target,
        trainer = trainer,
        shooter = shooter,
        shooter_class = shooter_class,
        secondary_actor = secondary_actor,
        secondary_handle = secondary_handle,
        secondary_parameter = secondary_parameter,
        weapon = initial_weapon,
        zoe_combat_action = zoe_combat_action,
        native_action_component = native_action_component,
        zoe_controller = zoe_controller,
    }

    local non_zoe_character_id = object()
    function non_zoe_character_id:ToString()
        return "SheepBall"
    end
    local non_zoe_parameter = object({ address = 8203 })
    function non_zoe_parameter:GetAddress()
        return self.address
    end
    function non_zoe_parameter:GetCharacterID()
        return non_zoe_character_id
    end
    state.objects.non_zoe_parameter = non_zoe_parameter

    local function skill_swap_array(values, count_appends)
        local storage = {}
        for index, value in ipairs(values or {}) do
            storage[index] = value
        end
        local array = object()
        function array:GetArrayNum()
            return #storage
        end
        function array:ForEach(callback)
            for index, value in ipairs(storage) do
                callback(index - 1, wrapped_parameter(value))
            end
        end
        setmetatable(array, {
            __newindex = function(_, index, value)
                if index ~= #storage + 1 then
                    error("mock skill-swap append index mismatch")
                end
                storage[index] = value
                if count_appends == true then
                    state.skill_swap_mastered_append_requests =
                        state.skill_swap_mastered_append_requests + 1
                end
            end,
        })
        return array, storage
    end

    function state:invoke_skill_swap(
        parameter_value,
        mastered_values,
        equipped_values
    )
        local mastered_array, mastered_storage = skill_swap_array(
            mastered_values,
            true
        )
        local equipped_array, equipped_storage = skill_swap_array(
            equipped_values,
            false
        )
        local swap_parameter = object({
            Individual = parameter_value or self.objects.parameter,
        })
        local swap_widget = object()
        function swap_widget:GetParam()
            return swap_parameter
        end
        function swap_widget:Setup(mastered, equipped)
            state.skill_swap_refresh_requests =
                state.skill_swap_refresh_requests + 1
            if mastered ~= mastered_array or equipped ~= equipped_array then
                error("mock skill-swap refresh arguments mismatch")
            end
        end
        self:invoke_hook(
            "/Game/Pal/Blueprint/UI/UserInterface/MainMenu/Pal/"
                .. "WBP_MainMenu_PalSkillSwap."
                .. "WBP_MainMenu_PalSkillSwap_C:Setup",
            "before",
            swap_widget,
            mastered_array,
            equipped_array
        )
        return mastered_storage, equipped_storage
    end

    function state:set_active_flag(value)
        self.active_flag = value
    end

    function state:set_skill_swap_boundary_loaded(value)
        self.skill_swap_boundary_loaded = value == true
    end

    function state:set_actor_available(value)
        self.actor_available = value == true
    end

    function state:set_actor_lookup_failure(value)
        self.actor_lookup_failure = value == true
    end

    function state:set_actor_unwrap_failure(value)
        self.actor_unwrap_failure = value == true
    end

    function state:set_party_zoe_available(value)
        self.party_zoe_available = value == true
    end

    function state:set_party_zoe_slot(value)
        value = tonumber(value)
        if value == nil or value < 0 or value > 4
            or value ~= math.floor(value)
        then
            error("mock party Zoe slot must be an integer from 0 through 4")
        end
        self.party_zoe_slot = value
    end

    function state:set_party_slot_unwrap_failure(value)
        self.party_slot_unwrap_failure = value == true
    end

    function state:set_handle_identity_failure(value)
        self.handle_identity_failure = value == true
    end

    function state:set_slot_probe_failure(value)
        self.slot_probe_failure = value == true
    end

    function state:set_controller_valid(value)
        if value == true then
            self.controller_return = self.objects.controller
        else
            self.controller_return = self.objects.invalid_controller
        end
    end

    function state:replace_actor(address)
        local replacement = make_actor(address)
        self.objects.actor = replacement
        self.objects.zoe_combat_action.SelfActor = replacement
        return replacement
    end

    function state:set_active_skill_selection(waza, actor_value, is_waza)
        self.active_skill_waza = waza or 153
        self.objects.zoe_combat_action.NextIsWaza = is_waza ~= false
        self.objects.zoe_combat_action.NextWazaSlotIndex =
            self.active_skill_slot_index
        self.objects.zoe_combat_action.SelfActor =
            actor_value or self.objects.actor
    end

    function state:set_generator_weapon(
        weapon_type,
        address,
        identity_mode
    )
        if weapon_type == nil then
            self.generator_weapon = nil
            self.objects.generator.WeaponActorBP = nil
            self.objects.weapon = nil
            return nil
        end
        local replacement = make_weapon(
            address or 9302,
            weapon_type,
            identity_mode
        )
        self.generator_weapon = replacement
        self.objects.generator.WeaponActorBP = replacement
        self.objects.weapon = replacement
        return replacement
    end

    function state:set_shooter_weapon(weapon_value)
        self.shooter_weapon = weapon_value
        if weapon_settings.shooter_member_route == true then
            self.objects.shooter.HasWeapon = weapon_value
        end
    end

    function state:set_fire_state(firing, request_pull, hold, shooting_hold)
        self.shooter_firing = firing == true
        self.shooter_request_pull = request_pull == true
        self.shooter_hold = hold == true
        self.shooter_shooting_hold = shooting_hold == true
        self.objects.shooter.bIsShooting = self.shooter_firing
        self.objects.shooter.bIsRequestPullTrigger = self.shooter_request_pull
        self.objects.shooter.bIsHoldTrigger = self.shooter_hold
        self.objects.shooter.bIsShootingHold = self.shooter_shooting_hold
    end

    function state:make_weapon(address, weapon_type, identity_mode)
        return make_weapon(address, weapon_type or 3, identity_mode)
    end

    function state:set_target_present(value)
        self.target_present = value == true
        self:update_target_routes()
    end

    function state:set_route(route)
        self.route = route
        self.route_values_enabled = false
        self:update_target_routes()
    end

    function state:set_route_value(source, route, value)
        self.route_values_enabled = true
        self.route_values[source] = self.route_values[source] or {}
        self.route_values[source][route] = value
        self:update_target_routes()
    end

    function state:clear_route_values()
        self.route_values_enabled = true
        self.route_values = {}
        self:update_target_routes()
    end

    function state:set_target_active(value)
        self.target_active = value
    end

    function state:set_target_dead(value)
        self.target_dead = value
    end

    function state:set_target_relation(friend, enemy)
        self.target_friend = friend
        self.target_enemy = enemy
    end

    function state:set_target_address_change_at(read_count, changed_address)
        self.target_address_change_at = read_count
        self.target_address_changed = changed_address or self.target_address_changed
    end

    -- Production PartnerData runs against reflected table/enum fixtures. Rows
    -- begin absent and must be added and read back through the real module.
    local function partner_fname(text)
        assert(type(text) == "string", "FName input must be a string")
        return { ToString = function() return text end }
    end
    local partner_objects = {}
    state.partner_data_tables = {}
    state.partner_data_add_row_calls = 0
    state.partner_data_find_row_calls = 0
    local function partner_metadata(path, fields)
        local metadata = typed_object("ScriptStruct " .. path,
            "Class /Script/CoreUObject.ScriptStruct")
        metadata.fields = fields
        function metadata:ForEachProperty(callback)
            for name, descriptor in pairs(self.fields) do
                local property = object()
                function property:GetFName() return partner_fname(name) end
                function property:GetClass()
                    return { GetFName = function() return partner_fname(descriptor.kind) end }
                end
                function property:GetStruct() return descriptor.struct end
                function property:GetEnum() return partner_objects[descriptor.enum] end
                callback(property)
            end
        end
        partner_objects[path] = metadata
        return metadata
    end
    local active_metadata = partner_metadata(
        "/Script/Pal.PalPassivePartnerSkillActiveSkillParameters", {
            SkillName = { kind = "NameProperty" },
            WazaID = { kind = "EnumProperty", enum = "/Script/Pal.EPalWazaID" },
            bIdlelCostDecreaseEveryFrame = { kind = "BoolProperty" },
            bIsExecSkillContinuation = { kind = "BoolProperty" },
            bIsOneShotRideAction = { kind = "BoolProperty" },
            ActiveSkill_MainValue_Overview_EditorOnly = { kind = "NameProperty" },
            IsRidingActiveSkillNotWeapon = { kind = "BoolProperty" },
            RidingActiveSkillNotWeaponCondition = { kind = "EnumProperty",
                enum = "/Script/Pal.EPalRidingActiveSkillNotWeaponCondition" },
            bIsToggleRidingActiveSkillNotWeapon = { kind = "BoolProperty" },
        })
    local database_metadata = partner_metadata("/Script/Pal.PalPartnerSkillDatabaseRow", {
        DevName = { kind = "NameProperty" },
        EffectTime = { kind = "FloatProperty" },
        CoolDownTime = { kind = "FloatProperty" },
        ExecCost = { kind = "FloatProperty" },
        IdleCost = { kind = "FloatProperty" },
        CanThrowPal = { kind = "BoolProperty" },
        CanChangeWeapon = { kind = "BoolProperty" },
        IsToggleKey = { kind = "BoolProperty" },
        TriggerType = { kind = "EnumProperty", enum = "/Script/Pal.EPalPartnerSkillTriggerType" },
    })
    local parameter_metadata = partner_metadata("/Script/Pal.PalPartnerSkillParameterDataRow", {
        RestrictionItems = { kind = "ArrayProperty" },
        PassiveSkills = { kind = "ArrayProperty" },
        ActiveSkill = { kind = "StructProperty", struct = active_metadata },
    })
    for enum_name, members in pairs({
        EPalPartnerSkillTriggerType = { None = 0, PlayerTrigger = 7 },
        EPalWazaID = { None = 0 },
        EPalRidingActiveSkillNotWeaponCondition = { None = 0 },
    }) do
        local path = "/Script/Pal." .. enum_name
        local enum = typed_object("Enum " .. path, "Class /Script/CoreUObject.Enum")
        function enum:ForEachName(callback)
            for name, number in pairs(members) do
                callback(partner_fname(enum_name .. "::" .. name), number)
            end
        end
        partner_objects[path] = enum
    end
    local function copy_partner_row(payload, metadata)
        local row = {}
        for name, value in pairs(payload) do
            local descriptor = assert(metadata.fields[name], "unknown table property: " .. name)
            if descriptor.kind == "NameProperty" then
                assert(type(value) == "table" and type(value.ToString) == "function",
                    "NameProperty requires an FName wrapper")
                row[name] = partner_fname(value:ToString())
            elseif descriptor.kind == "StructProperty" then
                row[name] = copy_partner_row(value, descriptor.struct)
            elseif descriptor.kind == "ArrayProperty" then
                assert(type(value) == "table", "ArrayProperty requires a table")
                local count = #value
                row[name] = { GetArrayNum = function() return count end }
            else
                local required_type = descriptor.kind == "BoolProperty" and "boolean" or "number"
                assert(type(value) == required_type, "incorrect scalar type: " .. name)
                row[name] = value
            end
        end
        return row
    end
    local function partner_table(path, metadata)
        local data = typed_object("DataTable " .. path, "Class /Script/Engine.DataTable", { rows = {} })
        function data:GetRowStruct() return metadata end
        function data:FindRow(name)
            assert(type(name) == "string", "FindRow requires a row-name string")
            state.partner_data_find_row_calls = state.partner_data_find_row_calls + 1
            return self.rows[name]
        end
        function data:AddRow(name, payload)
            assert(type(name) == "string" and type(payload) == "table", "AddRow requires a name and table")
            assert(self.rows[name] == nil, "fixture rows must not be overwritten")
            self.rows[name] = copy_partner_row(payload, metadata)
            state.partner_data_add_row_calls = state.partner_data_add_row_calls + 1
            -- Like the actual binding, return values do not certify success.
        end
        partner_objects[path] = data
        state.partner_data_tables[path] = data
    end
    partner_table("/Game/Pal/DataTable/PartnerSkill/DT_PartnerSkill.DT_PartnerSkill", database_metadata)
    partner_table("/Game/Pal/DataTable/PassiveSkill/DT_PartnerSkillParameter.DT_PartnerSkillParameter",
        parameter_metadata)
    state.partner_data_objects = partner_objects

    local api = {}
    function api.FindOrAddFName(value) return partner_fname(value) end
    function api.ExecuteInGameThreadWithDelay(delay_ms, callback)
        state.next_handle = state.next_handle + 1
        local action_handle = state.next_handle
        state.delayed[action_handle] = {
            callback = callback,
            delay_ms = delay_ms,
            looping = false,
        }
        return action_handle
    end
    if settings.looping_delay_unavailable ~= true then
        function api.LoopInGameThreadWithDelay(delay_ms, callback)
            state.next_handle = state.next_handle + 1
            local action_handle = state.next_handle
            state.delayed[action_handle] = {
                callback = callback,
                delay_ms = delay_ms,
                looping = true,
            }
            return action_handle
        end
    end
    function api.CancelDelayedAction(action_handle)
        state.delayed[action_handle] = nil
        return true
    end
    function api.FindAllOf(class_name)
        if class_name == "BP_ZoeMultiGuidedMissileProjectile_C" and #state.missiles > 0 then
            return state.missiles
        end
        return nil
    end
    function api.FindFirstOf(class_name)
        if state.world_ready and class_name == "PalGameStateInGame" then
            return game_state
        end
        if state.world_ready and class_name == "PalPlayerCharacter" then
            return trainer
        end
        if state.world_ready and class_name == "PalNetworkIndividualComponent" then
            return network_individual
        end
        return nil
    end
    function api.StaticFindObject(path)
        if partner_objects[path] ~= nil then return partner_objects[path] end
        if path == "/Script/Pal.PalShooterComponent:PullTrigger"
            or path == "/Script/Pal.PalShooterComponent:ReleaseTrigger"
            or path == "/Script/Pal.PalShooterComponent:SetShootingHold"
            or path == "/Script/Pal.PalShooterComponent:OnShootBullet"
            or path == "/Script/Pal.PalMonsterEquipWeaponBase:ShootOneBullet"
        then
            if trigger_settings.missing_paths ~= nil
                and trigger_settings.missing_paths[path] == true
            then
                return nil
            end
            return object({ path = path })
        end
        if path == "/Script/Pal.PalAIActionCombatBase:StartNextAction_Event" then
            return object({ path = path })
        end
        if path ==
            "/Script/Pal.PalOtomoHolderComponentBase:OnChangeOtomoActive"
            and settings.lifecycle_hook_loaded == true
        then
            return object({ path = path })
        end
        if path == "/Script/Pal.PalOtomoHolderComponentBase:OnUpdateSlot"
            and settings.lifecycle_hook_loaded == true
            and settings.roster_hook_loaded ~= false
        then
            return object({ path = path })
        end
        if path == "/Game/Pal/Blueprint/UI/UserInterface/MainMenu/Pal/"
            .. "WBP_MainMenu_PalSkillSwap."
            .. "WBP_MainMenu_PalSkillSwap_C:Setup"
        then
            if state.skill_swap_boundary_loaded == true then
                return object({ path = path })
            end
            return nil
        end
        if path:find("BP_OtomoPalHolderComponent", 1, true) then
            return holder_class
        end
        if path == "/Script/Pal.PalUtility"
            and combat.pal_utility_missing ~= true
        then
            return utility_class
        end
        if path == "/Script/Pal.PalCharacterParameterComponent"
            and combat.parameter_class_missing ~= true
        then
            return parameter_component_class
        end
        if path == "/Script/Pal.PalShooterComponent" then
            return shooter_class
        end
        return nil
    end
    function api.RegisterHook(path, before, after)
        state.next_handle = state.next_handle + 1
        local before_id = state.next_handle
        state.next_handle = state.next_handle + 1
        local after_id = state.next_handle
        state.hooks[path] = {
            after = after,
            after_id = after_id,
            before = before,
            before_id = before_id,
        }
        state.hook_registration_counts[path] =
            (state.hook_registration_counts[path] or 0) + 1
        return before_id, after_id
    end
    function api.UnregisterHook(path)
        state.hook_unregistration_counts[path] =
            (state.hook_unregistration_counts[path] or 0) + 1
        state.hooks[path] = nil
        return true
    end
    function api.RegisterLoadMapPreHook(callback)
        state.load_map_pre_hooks[#state.load_map_pre_hooks + 1] = callback
        return #state.load_map_pre_hooks
    end
    function api.RegisterLoadMapPostHook(callback)
        state.load_map_post_hooks[#state.load_map_post_hooks + 1] = callback
        return #state.load_map_post_hooks
    end
    function api.RegisterConsoleCommandHandler(name, handler)
        if state.commands[name] ~= nil then
            return false
        end
        state.commands[name] = handler
        return true
    end
    function api.UnregisterConsoleCommandHandler(name)
        state.commands[name] = nil
        return true
    end

    function state:count(table_value)
        local total = 0
        for _ in pairs(table_value) do
            total = total + 1
        end
        return total
    end

    function state:current_action()
        local selected_handle = nil
        local selected_action = nil
        for action_handle, action in pairs(self.delayed) do
            if selected_action == nil
                or action.delay_ms < selected_action.delay_ms
                or (
                    action.delay_ms == selected_action.delay_ms
                    and action_handle < selected_handle
                )
            then
                selected_handle = action_handle
                selected_action = action
            end
        end
        return selected_handle, selected_action
    end

    function state:invoke_load_map_pre()
        local results = {}
        for _, callback in ipairs(self.load_map_pre_hooks) do
            results[#results + 1] = callback()
        end
        return results
    end

    function state:invoke_load_map_post()
        local results = {}
        for _, callback in ipairs(self.load_map_post_hooks) do
            results[#results + 1] = callback()
        end
        return results
    end

    function state:invoke(action_handle)
        local action = self.delayed[action_handle]
        assert(action ~= nil, "mock action is not registered")
        if action.looping ~= true then
            self.delayed[action_handle] = nil
        end
        local result = action.callback()
        if result == nil then
            return {
                code = "mock_callback_completed",
                ok = true,
                value = true,
                verified = true,
            }
        end
        return result
    end


    function state:invoke_hook(path, phase, receiver, ...)
        local hook = self.hooks[path]
        assert(hook ~= nil, "mock hook is not registered: " .. tostring(path))
        local callback = phase == "after" and hook.after or hook.before
        assert(callback ~= nil, "mock hook phase is unavailable: " .. tostring(phase))
        local arguments = table.pack(...)
        local wrapped = {}
        for index = 1, arguments.n do
            wrapped[index] = wrapped_parameter(arguments[index])
        end
        return callback(
            wrapped_parameter(receiver),
            table.unpack(wrapped, 1, arguments.n)
        )
    end

    function state:invoke_hook_output(path, receiver, initial_value)
        local hook = self.hooks[path]
        assert(hook ~= nil, "mock hook is not registered: " .. tostring(path))
        assert(hook.after ~= nil,
            "mock hook output phase is unavailable: " .. tostring(path))
        local output = wrapped_parameter(initial_value)
        hook.after(wrapped_parameter(receiver), output)
        return output:get()
    end

    function state:invoke_active_skill(action_value)
        local receiver = action_value or self.objects.zoe_combat_action
        local hook_component = self.objects.native_action_component
        if active_skill_settings.native_hook_component_unavailable == true then
            hook_component = nil
        end
        self:invoke_hook(
            "/Script/Pal.PalAIActionCombatBase:StartNextAction_Event",
            "before",
            receiver,
            hook_component
        )
        self.active_skill_native_action_sequence =
            self.active_skill_native_action_sequence + 1
        local native_action = typed_object(
            "PalActionBase /Mock/StardustArrow_"
                .. tostring(self.active_skill_native_action_sequence),
            "BlueprintGeneratedClass /Mock/BP_Action_StardustArrow_C",
            { address = 8600 + self.active_skill_native_action_sequence }
        )
        function native_action:GetAddress()
            return self.address
        end
        local interrupted = receiver.bInterruptSkill == true
            and receiver.InterruptSkillSlotID == state.active_skill_slot_index
        receiver.bInterruptSkill = false
        if active_skill_settings.native_action_not_started == true
            or interrupted
        then
            current_native_action = native_action_before
        else
            current_native_action = native_action
        end
        if active_skill_settings.native_post_hook_skipped == true then
            return nil
        end
        return self:invoke_hook(
            "/Script/Pal.PalAIActionCombatBase:StartNextAction_Event",
            "after",
            receiver,
            hook_component
        )
    end

    return api, state
end

return MockUE4SS
