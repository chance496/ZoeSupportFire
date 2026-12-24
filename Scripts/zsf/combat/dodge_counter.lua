local DodgePolicy = require("zsf.combat.dodge_policy")
local Result = require("zsf.result")
local UnrealParam = require("zsf.unreal_param")

local DodgeCounter = {}
DodgeCounter.__index = DodgeCounter

local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

DodgeCounter.STATES = {
    DORMANT = "DORMANT",
    ROLLING = "ROLLING",
}

local APPLICABILITY_HOOK = {
    key = "p2_dodge_counter_is_applicable_damage",
    path = "/Script/Pal.PalUtility:IsApplicableDamage",
    route = "PAL_UTILITY_IS_APPLICABLE_DAMAGE",
}
local NATIVE_ROUTE_CALLBACK = "ZSF_NativeDamageRouteV2"
local NATIVE_DECISION_CALLBACK = "ZSF_NativeDamageDecisionV2"
local NATIVE_BRIDGE_READY_CALLBACK = "ZSF_NativeBridgeOnReady"
local NATIVE_POPUP_EVENT_CALLBACK = "ZSF_NativeDamagePopupEvent"
-- 액션 게이트(옵셔널, ABI v2). 브리지가 안전 지점(on_update)에서 250ms
-- 마다 context 8값(활성·조이 컴포넌트 주소·탑승/런처 플래그·차단 클래스
-- 주소 4개)을 당겨 캐시하고, PlayAction 훅은 그 정수만 비교한다 — 훅 안
-- Lua 재진입이 크래시 원인이었으므로(2026-08-18, v1 구조) 훅은 Lua 를
-- 절대 부르지 않는다. 정책은 헬리콥터 서비스가 소유하고 이 콜백은 위임만
-- 한다. 콜백이 없으면 게이트는 무동작이다.
local ACTION_GATE_ENABLED = true
local NATIVE_ACTION_GATE_CONTEXT_CALLBACK = "ZSF_NativeActionGateContextV2"
local NATIVE_MOUNTED_SP_VALIDATE_CALLBACK = "ZSF_NativeMountedSPValidateV1"
-- The native DLL lives for the process, while world transitions restart the Lua
-- services.  Keep its readiness proof outside world-scoped state so a map load
-- cannot install the global fallback alongside an already-active native bridge.
local NATIVE_BRIDGE_READY_LATCH = "ZSF_NativeBridgeReadyLatched"
local NATIVE_BRIDGE_FALLBACK_KEY = "p2_dodge_counter_native_fallback"
local NATIVE_BRIDGE_FALLBACK_MS = 1000
local NATIVE_DAMAGE_ROUTE = "PAL_DAMAGE_REACTION_PRE_PROCESS_NATIVE"
local NATIVE_DAMAGE_TRANSPORT = "NATIVE_DAMAGE_PIPELINE_SKIP"
local NATIVE_POPUP_ROUTE = "PAL_DAMAGE_POPUP_MANAGER_NATIVE"
local NATIVE_POPUP_TRANSPORT = "NATIVE_POPUP_REGISTRATION_SKIP"
local NATIVE_POPUP_EVENTS = {
    [1] = "DETECTED",
    [2] = "SUPPRESSED",
    [3] = "EXPIRED",
    [4] = "CONSUMED",
}
local NATIVE_DAMAGE_ROUTES = {
    FOREIGN = 0,
    ZOE = 1,
    MOUNTED_ZOE = 2,
}
local DIRECT_ATTACK_TYPES = {
    [0] = "WAZA",
    [1] = "WEAPON",
    [2] = "TURRET",
    [4] = "MINE",
}
local DODGE_WINDOW_KEY = "p2_dodge_counter_window"
local GRENADE_KEY_PREFIX = "p2_dodge_counter_grenade:"
local GRENADE_DETONATION_KEY_PREFIX =
    "p2_dodge_counter_grenade_detonation:"
local GRENADE_SAFETY_KEY_PREFIX =
    "p2_dodge_counter_grenade_safety:"
local DODGE_ACTION_LEFT = 71
local DODGE_ACTION_RIGHT = 72
local DODGE_WINDOW_MS = 800
local DECISION_CACHE_SECONDS = 0.075
-- 구르기 연출 쿨다운(초). 회피는 사격보다 우선한다(사용자 지정) - 구르기
-- 는 현재 액션이 무엇이든 선점한다. 다만 연타 보스 상대 구르기 폭풍이
-- 사격 재진입 창을 없애던 결함(0.6.10 실측: 10초에 5회 = 사격 기아)은
-- 이 쿨다운 하나가 구조적으로 막는다: 2초당 1회 상한(사용자 지정 -
-- 구르기 ~0.8초 + 재진입 ~1.2초), 쿨다운 중 선택된 회피는 무효화만
-- 적용된다.
local ROLL_PRESENTATION_COOLDOWN_SECONDS = 2.0
local PRIMITIVE_COMPONENT_CLASS = "/Script/Engine.PrimitiveComponent"
local BULLET_COLLISION_CHANNEL = 15
local COLLISION_RESPONSE_IGNORE = 0
local GRENADE_WEAPON_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
    .. "BP_ZoePinkFragGrenadeWeapon_NPC"
local GRENADE_WEAPON_CLASS_NAME = "BP_ZoePinkFragGrenadeWeapon_NPC_C"
local GRENADE_WEAPON_CLASS = GRENADE_WEAPON_ASSET
    .. "." .. GRENADE_WEAPON_CLASS_NAME
local GRENADE_PROJECTILE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
    .. "BP_ZoePinkFragGrenade_NPC"
local GRENADE_PROJECTILE_CLASS_NAME = "BP_ZoePinkFragGrenade_NPC_C"
local GRENADE_PROJECTILE_CLASS = GRENADE_PROJECTILE_ASSET
    .. "." .. GRENADE_PROJECTILE_CLASS_NAME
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
local GRENADE_EXPLOSION_CLASS_NAME = "BP_ZoeWazaExplosion_C"
local GRENADE_EXPLOSION_CLASS = GRENADE_EXPLOSION_ASSET
    .. "." .. GRENADE_EXPLOSION_CLASS_NAME
local BULLET_CREATOR_ASSET = "/Game/Pal/Blueprint/System/BP_PalBulletCreator"
local BULLET_CREATOR_CLASS_NAME = "BP_PalBulletCreator_C"
local BULLET_CREATOR_CLASS = BULLET_CREATOR_ASSET
    .. "." .. BULLET_CREATOR_CLASS_NAME
-- 사용자 조정 표면(0.9.0): 속도·피해는 매 투척 시 재판독되는 이 모듈
-- 테이블에서 읽는다(user_config 가 라이브로 쓴다). 중력은 탄도 해와
-- 짝이라 내부 고정이다.
local TUNING = {
    grenade_damage = 120,
    grenade_speed = 1800.0,
}
local GRENADE_GRAVITY = 1470.0
local GRENADE_SPAWN_DELAY_MS = 80
local GRENADE_FUSE_MS = 3000
local GRENADE_MIN_FLIGHT_SECONDS = 0.55
local GRENADE_MAX_FLIGHT_SECONDS = 1.20
local GRENADE_MAX_SPAWN_POSITION_ERROR = 100.0
local STATIC_MESH_COMPONENT_CLASS = "/Script/Engine.StaticMeshComponent"
local NIAGARA_COMPONENT_CLASS = "/Script/Niagara.NiagaraComponent"
local GAMEPLAY_STATICS_DEFAULT = "/Script/Engine.Default__GameplayStatics"
local GRENADE_PVP_WEAPON_DAMAGE = 0.1
local GRENADE_PVP_BUILDING_DAMAGE = 1.0
local GRENADE_PVP_GUILD_PAL_DAMAGE = 0.5
local SPAWN_FORWARD_OFFSET = 80.0
local SPAWN_HEIGHT_OFFSET = 110.0

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function vector_components(value)
    return Result.call(
        "dodge_counter_vector_components",
        function()
            return value.X, value.Y, value.Z
        end,
        function(x, y, z)
            return type(x) == "number"
                    and type(y) == "number"
                    and type(z) == "number",
                "vector components are unavailable"
        end
    )
end

local unwrap = UnrealParam.unwrap

local function unwrap_boolean(ue, value, operation)
    if type(value) == "boolean" then
        return Result.ok(value, "direct_boolean", operation)
    end
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and type(unwrapped.value) == "boolean" then
        return Result.ok(unwrapped.value, "wrapped_boolean", operation)
    end
    return Result.err(
        "applicability_return_unavailable",
        unwrapped.message or unwrapped.code,
        operation
    )
end

local function unwrap_hook_uobject(ue, value, operation)
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and ue:is_valid(unwrapped.value).ok then
        return Result.ok(unwrapped.value, "wrapped_uobject", operation)
    end
    if ue:is_valid(value).ok then
        return Result.ok(value, "direct_uobject", operation)
    end
    return Result.err(
        "hook_uobject_unavailable",
        unwrapped.message or unwrapped.code,
        operation
    )
end

local function optional_hook_uobject(ue, value, operation)
    if value == nil then
        return Result.ok(nil, "optional_uobject_missing", operation)
    end
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok then
        if unwrapped.value == nil then
            return Result.ok(nil, "optional_uobject_null", operation)
        end
        if ue:is_valid(unwrapped.value).ok then
            return Result.ok(
                unwrapped.value,
                "optional_wrapped_uobject",
                operation
            )
        end
    end
    if ue:is_valid(value).ok then
        return Result.ok(value, "optional_direct_uobject", operation)
    end
    return Result.ok(nil, "optional_uobject_unavailable", operation)
end

local function description_text(description)
    return string.lower(
        tostring(description.class or "")
            .. "|"
            .. tostring(description.full_name or "")
    )
end

local function looks_like_combat_character(description)
    local text = description_text(description)
    return text:find("palcharacter", 1, true) ~= nil
        or text:find("playercharacter", 1, true) ~= nil
        or text:find("bp_npc_", 1, true) ~= nil
        or text:find("palmonster", 1, true) ~= nil
end

local function looks_like_direct_attack_source(description)
    local text = description_text(description)
    if text:find("status", 1, true) ~= nil
        or text:find("condition", 1, true) ~= nil
        or text:find("environment", 1, true) ~= nil
        or text:find("fall", 1, true) ~= nil
    then
        return false
    end
    return text:find("bullet", 1, true) ~= nil
        or text:find("projectile", 1, true) ~= nil
        or text:find("damagearea", 1, true) ~= nil
        or text:find("attack", 1, true) ~= nil
        or text:find("weapon", 1, true) ~= nil
        or text:find("explosion", 1, true) ~= nil
        or text:find("grenade", 1, true) ~= nil
end

function DodgeCounter.new(root, ue, logger, hooks, actions, options)
    local settings = options or {}
    root.dodge_counter = {
        action_id = nil,
        active = false,
        attempts = 0,
        damage_ignored = 0,
        grenade_failures = 0,
        grenades_scheduled = 0,
        grenades_spawned = 0,
        grenade_begin_plays = 0,
        grenade_fuses_observed = 0,
        grenade_detonations = 0,
        grenade_damage_verified = 0,
        grenade_direction_verified = 0,
        grenade_lifecycle_verified = 0,
        grenade_visual_identity_verified = 0,
        grenade_visibility_verified = 0,
        grenade_monitor_registrations = 0,
        grenade_diagnostics_enabled = settings.grenade_diagnostics ~= nil,
        grenade_impact_schedules = 0,
        grenade_core_block_skips = 0,
        core_asset_blocked = false,
        core_asset_failures = 0,
        damage_callbacks = 0,
        defender_mismatches = 0,
        last_grenade_address = nil,
        last_reason = "NONE",
        last_roll_started_at = nil,
        last_terminal = "NONE",
        nullified_without_roll = 0,
        owner = nil,
        owner_count = 0,
        rolls_skipped_cooldown = 0,
        rolls_started = 0,
        state = DodgeCounter.STATES.DORMANT,
        applicability_callbacks = 0,
        applicability_original_false = 0,
        applicability_original_true = 0,
        applicability_exact_zoe = 0,
        applicability_overrides = 0,
        applicability_pass_through = 0,
        applicability_duplicate_checks = 0,
        applicability_active_roll_rejections = 0,
        applicability_identity_failures = 0,
        applicability_source_failures = 0,
        applicability_unwrap_failures = 0,
        applicability_boundary_proven = false,
        applicability_boundary_proof_events = 0,
        native_bridge_callbacks = 0,
        native_bridge_route_callbacks = 0,
        native_bridge_route_foreign = 0,
        native_bridge_route_zoe = 0,
        native_bridge_route_mounted_zoe = 0,
        native_bridge_full_lua_decisions = 0,
        native_bridge_direct_callbacks = 0,
        native_bridge_filtered_callbacks = 0,
        native_bridge_exact_zoe = 0,
        native_bridge_rejections = 0,
        native_bridge_pass_through = 0,
        native_bridge_duplicate_checks = 0,
        native_bridge_active_roll_rejections = 0,
        native_bridge_identity_failures = 0,
        native_bridge_source_failures = 0,
        native_bridge_errors = 0,
        native_bridge_boundary_proven = false,
        native_bridge_boundary_proof_events = 0,
        native_bridge_ready = false,
        native_bridge_ready_events = 0,
        damage_popup_hook_active = false,
        damage_popup_candidates = 0,
        damage_popup_detected = 0,
        damage_popup_suppressed = 0,
        damage_popup_tokens_consumed = 0,
        damage_popup_tokens_expired = 0,
        applicability_fallback_active = false,
        applicability_fallback_activations = 0,
        -- Kept as zero-valued compatibility fields for existing diagnostics.
        damage_process_probe_callbacks = 0,
        damage_process_probe_after_callbacks = 0,
        damage_process_probe_exact_zoe = 0,
        damage_process_probe_hp_decreases = 0,
        damage_process_probe_positive = 0,
        damage_process_probe_timing_failures = 0,
        damage_process_probe_timing_pairs = 0,
        damage_process_probe_identity_failures = 0,
        damage_process_probe_unwrap_failures = 0,
        damage_boundary_proven = false,
        damage_boundary_proof_events = 0,
    }
    return setmetatable({
        actions = actions,
        bullet_class = nil,
        bullet_creator = nil,
        bullet_collision_snapshot = nil,
        bullet_collision_dirty_lease = nil,
        combat = settings.combat,
        core_asset_failure = nil,
        clock = settings.clock or os.clock,
        decision_cache = {},
        deployment_serial = tonumber(root.deployment_serial),
        last_recall_serial = nil,
        recall_retired = false,
        hooks = hooks,
        logger = logger,
        applicability_observation_counts = {},
        pending_grenade_keys = {},
        grenade_begin_play_hook_active = false,
        grenade_blueprint_events = {},
        grenade_diagnostics = settings.grenade_diagnostics,
        grenade_explosion_class = nil,
        grenade_flights = {},
        grenade_fuse_hook_active = false,
        grenade_material = nil,
        grenade_mesh = nil,
        grenade_weapon = nil,
        gameplay_statics = nil,
        pending_start_context = nil,
        last_start_result = nil,
        native_bridge_callback = nil,
        native_route_callback = nil,
        native_bridge_ready_callback = nil,
        native_popup_event_callback = nil,
        applicability_fallback_enabled =
            settings.applicability_fallback_enabled ~= false,
        previous_native_bridge_callback = nil,
        previous_native_route_callback = nil,
        previous_native_bridge_ready_callback = nil,
        previous_native_popup_event_callback = nil,
        primitive_component_class = nil,
        random = settings.random or math.random,
        record = nil,
        root = root,
        safety = settings.safety,
        ue = ue,
    }, DodgeCounter)
end

function DodgeCounter:block_core_asset_service(path, operation, failure)
    if self.core_asset_failure == nil then
        self.core_asset_failure = {
            operation = operation,
            path = path,
            reason = failure and (failure.code or failure.message)
                or "CACHE_MISS",
        }
        local state = self.root.dodge_counter
        state.core_asset_blocked = true
        state.core_asset_failures = state.core_asset_failures + 1
        self.logger:emit("ERROR", "dodge_core_asset_service_blocked", {
            operation = operation,
            path = path,
            reason = self.core_asset_failure.reason,
            synchronous_retry = false,
        })
    end
    return Result.err(
        "dodge_core_asset_not_warmed",
        tostring(self.core_asset_failure.path),
        operation,
        { failure = self.core_asset_failure }
    )
end

function DodgeCounter:observe_applicability(kind, fields, limit)
    local observation_kind = tostring(kind or "unknown")
    local maximum = tonumber(limit) or 5
    local count = self.applicability_observation_counts[observation_kind] or 0
    if count >= maximum then
        return
    end
    count = count + 1
    self.applicability_observation_counts[observation_kind] = count
    local record = {
        kind = observation_kind,
        observation = count,
        observation_limit = maximum,
        route = APPLICABILITY_HOOK.route,
    }
    for key, value in pairs(fields or {}) do
        record[key] = value
    end
    self.logger:emit("INFO", "dodge_applicability_observed", record)
end

function DodgeCounter:stable_address(object, operation)
    local first = self.ue:address(object)
    local second = self.ue:address(object)
    if not first.ok or not second.ok then
        return Result.err(
            "dodge_actor_address_unavailable",
            operation,
            operation
        )
    end
    local first_text = tostring(first.value)
    if first_text ~= tostring(second.value) then
        return Result.err(
            "dodge_actor_address_unstable",
            operation,
            operation
        )
    end
    return Result.ok(first_text, "dodge_actor_address_stable", operation)
end

function DodgeCounter:install_native_bridge_callback()
    if self.native_bridge_callback ~= nil then
        return Result.ok(
            false,
            "native_dodge_bridge_callback_already_installed",
            "dodge_native_bridge_install"
        )
    end
    self.previous_native_route_callback = rawget(_G, NATIVE_ROUTE_CALLBACK)
    self.previous_native_bridge_callback = rawget(_G, NATIVE_DECISION_CALLBACK)
    self.previous_native_bridge_ready_callback =
        rawget(_G, NATIVE_BRIDGE_READY_CALLBACK)
    self.previous_native_popup_event_callback =
        rawget(_G, NATIVE_POPUP_EVENT_CALLBACK)
    self.previous_native_action_gate_context_callback =
        rawget(_G, NATIVE_ACTION_GATE_CONTEXT_CALLBACK)
    self.previous_native_mounted_sp_validate_callback =
        rawget(_G, NATIVE_MOUNTED_SP_VALIDATE_CALLBACK)
    self.native_route_callback = function(defender_address)
        return self:native_damage_route_v2(defender_address)
    end
    self.native_bridge_callback = function(
        receiver,
        attacker,
        attack_type,
        weapon_type,
        is_explosion,
        damage_info_address,
        popup_boundary
    )
        local called, should_reject = pcall(
            self.on_native_damage,
            self,
            receiver,
            attacker,
            attack_type,
            weapon_type,
            is_explosion,
            damage_info_address,
            popup_boundary
        )
        if not called then
            local state = self.root.dodge_counter
            state.native_bridge_errors = state.native_bridge_errors + 1
            state.last_reason = "NATIVE_BRIDGE_LUA_ERROR"
            self.logger:emit("ERROR", "dodge_native_bridge_lua_error", {
                error = tostring(should_reject),
                return_to_native = false,
            })
            return false
        end
        return should_reject == true
    end
    self.native_popup_event_callback = function(event_code, count)
        local state = self.root.dodge_counter
        local event = NATIVE_POPUP_EVENTS[tonumber(event_code)]
        local amount = math.max(0, math.floor(tonumber(count) or 0))
        if event == nil or amount == 0 then
            return false
        end
        if event == "DETECTED" then
            state.damage_popup_candidates =
                state.damage_popup_candidates + amount
        elseif event == "SUPPRESSED" then
            state.damage_popup_suppressed =
                state.damage_popup_suppressed + amount
        elseif event == "EXPIRED" then
            state.damage_popup_tokens_expired =
                state.damage_popup_tokens_expired + amount
        elseif event == "CONSUMED" then
            state.damage_popup_tokens_consumed =
                state.damage_popup_tokens_consumed + amount
        end
        return true
    end
    self.native_bridge_ready_callback = function(popup_hook_active, abi_version)
        local state = self.root.dodge_counter
        if state.active ~= true or self.root.active ~= true then
            return false
        end
        if abi_version ~= nil and tonumber(abi_version) ~= 2 then
            state.last_reason = "NATIVE_BRIDGE_ABI_MISMATCH"
            return false
        end
        state.damage_popup_hook_active = popup_hook_active == true
        rawset(_G, NATIVE_BRIDGE_READY_LATCH, true)
        if state.native_bridge_ready == true then
            return true
        end
        self.actions:cancel(
            NATIVE_BRIDGE_FALLBACK_KEY,
            "native_bridge_ready"
        )
        if state.applicability_fallback_active == true then
            local removed = self.hooks:unregister(
                APPLICABILITY_HOOK.key,
                "native_bridge_ready"
            )
            if not removed.ok then
                self.logger:result(
                    "ERROR",
                    "dodge_applicability_fallback_remove_failed",
                    removed
                )
                return false
            end
            state.applicability_fallback_active = false
        end
        state.native_bridge_ready = true
        state.native_bridge_ready_events =
            state.native_bridge_ready_events + 1
        self.logger:emit("INFO", "dodge_native_bridge_ready", {
            callback = NATIVE_BRIDGE_READY_CALLBACK,
            applicability_fallback_active = false,
            damage_popup_hook_active = state.damage_popup_hook_active,
        })
        return true
    end
    -- 액션 게이트 위임 콜백(ABI v2, 8값). 정책은 헬리콥터 서비스가
    -- 소유한다. 서비스가 아직 없거나 오류면 게이트를 닫은 것으로 답해
    -- 스톡 동작을 유지한다. 브리지는 pull 마다 누적 게이트 텔레메트리
    -- 4종(PlayAction 제거·승격 퍼지·게이트 컴포넌트 목격·클래스 일치)을
    -- 인자로 전달한다(구 브리지는 인자 없이 불러도 무해).
    self.native_action_gate_context_callback = function(
        removals,
        purges,
        hits,
        matches
    )
        local helicopter = self.root.helicopter_service
        if type(helicopter) ~= "table"
            or type(helicopter.action_gate_context) ~= "function"
        then
            return false, 0, false, false, 0, 0, 0, 0
        end
        local ok, active, component, mounted, launcher,
            class_a, class_b, class_c, class_d = pcall(
                helicopter.action_gate_context,
                helicopter,
                removals,
                purges,
                hits,
                matches
            )
        if not ok then
            return false, 0, false, false, 0, 0, 0, 0
        end
        return active == true,
            component or 0,
            mounted == true,
            launcher == true,
            class_a or 0,
            class_b or 0,
            class_c or 0,
            class_d or 0
    end
    self.native_mounted_sp_validate_callback = function(parameter_address, lease_id)
        local helicopter = self.root.helicopter_service
        if self.root.active ~= true or type(helicopter) ~= "table"
            or type(helicopter.validate_mounted_sp_lease) ~= "function"
        then
            return false
        end
        local ok, allowed = pcall(helicopter.validate_mounted_sp_lease,
            helicopter, parameter_address, lease_id)
        return ok and allowed == true
    end
    rawset(_G, NATIVE_MOUNTED_SP_VALIDATE_CALLBACK,
        self.native_mounted_sp_validate_callback)
    rawset(_G, NATIVE_ROUTE_CALLBACK, self.native_route_callback)
    rawset(_G, NATIVE_DECISION_CALLBACK, self.native_bridge_callback)
    -- 게이트가 비활성이면 콜백을 전역에 등록하지 않는다. 브리지는 콜백을
    -- 못 찾아 게이트를 무동작으로 유지한다(스톡 액션 흐름).
    if ACTION_GATE_ENABLED then
        rawset(
            _G,
            NATIVE_ACTION_GATE_CONTEXT_CALLBACK,
            self.native_action_gate_context_callback
        )
    end
    rawset(
        _G,
        NATIVE_BRIDGE_READY_CALLBACK,
        self.native_bridge_ready_callback
    )
    rawset(
        _G,
        NATIVE_POPUP_EVENT_CALLBACK,
        self.native_popup_event_callback
    )
    local state = self.root.dodge_counter
    if rawget(_G, NATIVE_BRIDGE_READY_LATCH) == true then
        state.native_bridge_ready = true
        -- A latched bridge predates this Lua runtime. Its ready callback is
        -- still invoked on attachment and will replace this conservative
        -- value with the current optional popup-hook state.
        state.damage_popup_hook_active = false
        self.logger:emit("INFO", "dodge_native_bridge_ready_latched", {
            callback = NATIVE_BRIDGE_READY_CALLBACK,
            applicability_fallback_active = false,
        })
    end
    self.logger:emit("INFO", "dodge_native_bridge_callback_installed", {
        callback = NATIVE_DECISION_CALLBACK,
        route_callback = NATIVE_ROUTE_CALLBACK,
        popup_event_callback = NATIVE_POPUP_EVENT_CALLBACK,
        abi_version = 2,
        reject_contract = "TRUE_SKIPS_COMPLETE_NATIVE_DAMAGE_PIPELINE",
        route = NATIVE_DAMAGE_ROUTE,
    })
    return Result.ok(
        true,
        "native_dodge_bridge_callback_installed",
        "dodge_native_bridge_install"
    )
end

function DodgeCounter:remove_native_bridge_callback()
    if self.native_bridge_callback == nil
        and self.native_route_callback == nil
        and self.native_bridge_ready_callback == nil
        and self.native_popup_event_callback == nil
        and self.native_mounted_sp_validate_callback == nil
    then
        return Result.ok(
            false,
            "native_dodge_bridge_callback_not_installed",
            "dodge_native_bridge_remove"
        )
    end
    local helicopter = self.root.helicopter_service
    if self.native_mounted_sp_validate_callback ~= nil
        and type(helicopter) == "table"
        and type(helicopter.release_mounted_sp_lease) == "function"
    then
        pcall(helicopter.release_mounted_sp_lease,
            helicopter, helicopter.mounted_session)
    end
    if rawget(_G, NATIVE_ROUTE_CALLBACK) == self.native_route_callback then
        rawset(
            _G,
            NATIVE_ROUTE_CALLBACK,
            self.previous_native_route_callback
        )
    end
    if rawget(_G, NATIVE_DECISION_CALLBACK) == self.native_bridge_callback then
        rawset(
            _G,
            NATIVE_DECISION_CALLBACK,
            self.previous_native_bridge_callback
        )
    end
    if rawget(_G, NATIVE_BRIDGE_READY_CALLBACK)
        == self.native_bridge_ready_callback
    then
        rawset(
            _G,
            NATIVE_BRIDGE_READY_CALLBACK,
            self.previous_native_bridge_ready_callback
        )
    end
    if rawget(_G, NATIVE_POPUP_EVENT_CALLBACK)
        == self.native_popup_event_callback
    then
        rawset(
            _G,
            NATIVE_POPUP_EVENT_CALLBACK,
            self.previous_native_popup_event_callback
        )
    end
    if rawget(_G, NATIVE_ACTION_GATE_CONTEXT_CALLBACK)
        == self.native_action_gate_context_callback
    then
        rawset(
            _G,
            NATIVE_ACTION_GATE_CONTEXT_CALLBACK,
            self.previous_native_action_gate_context_callback
        )
    end
    if rawget(_G, NATIVE_MOUNTED_SP_VALIDATE_CALLBACK)
        == self.native_mounted_sp_validate_callback
    then
        rawset(_G, NATIVE_MOUNTED_SP_VALIDATE_CALLBACK,
            self.previous_native_mounted_sp_validate_callback)
    end
    self.native_bridge_callback = nil
    self.native_route_callback = nil
    self.native_bridge_ready_callback = nil
    self.native_popup_event_callback = nil
    self.native_action_gate_context_callback = nil
    self.native_mounted_sp_validate_callback = nil
    self.previous_native_bridge_callback = nil
    self.previous_native_route_callback = nil
    self.previous_native_bridge_ready_callback = nil
    self.previous_native_popup_event_callback = nil
    self.previous_native_action_gate_context_callback = nil
    self.previous_native_mounted_sp_validate_callback = nil
    return Result.ok(
        true,
        "native_dodge_bridge_callback_removed",
        "dodge_native_bridge_remove"
    )
end

function DodgeCounter:register_applicability_fallback()
    local state = self.root.dodge_counter
    if state.native_bridge_ready == true then
        return Result.ok(
            false,
            "native_bridge_ready_no_fallback",
            "dodge_applicability_fallback"
        )
    end
    if state.applicability_fallback_active == true then
        return Result.ok(
            false,
            "applicability_fallback_already_active",
            "dodge_applicability_fallback"
        )
    end
    local registered = self.hooks:register_hook(
        APPLICABILITY_HOOK.key,
        APPLICABILITY_HOOK.path,
        nil,
        function(
            context_param,
            return_param,
            causer_param,
            receiver_param,
            component_param
        )
            return self:on_applicability_result(
                context_param,
                return_param,
                causer_param,
                receiver_param,
                component_param
            )
        end
    )
    if registered.ok then
        state.applicability_fallback_active = true
        state.applicability_fallback_activations =
            state.applicability_fallback_activations + 1
        self.logger:emit("WARN", "dodge_applicability_fallback_activated", {
            delay_ms = NATIVE_BRIDGE_FALLBACK_MS,
            path = APPLICABILITY_HOOK.path,
            reason = "native_bridge_not_ready",
        })
    end
    return registered
end

function DodgeCounter:start()
    local state = self.root.dodge_counter
    if state.active == true then
        return Result.ok(false, "dodge_counter_already_started", "dodge_start")
    end
    state.active = true
    local native_callback = self:install_native_bridge_callback()
    if not native_callback.ok then
        state.active = false
        return native_callback
    end
    local fallback = Result.ok(
        false,
        "native_bridge_ready_no_fallback_timer",
        "dodge_applicability_fallback"
    )
    if state.native_bridge_ready ~= true
        and self.applicability_fallback_enabled == true
    then
        local fallback_token = self.root:make_runtime_token(
            self.root:next_action_id()
        )
        fallback = self.actions:schedule_unique(
            NATIVE_BRIDGE_FALLBACK_KEY,
            NATIVE_BRIDGE_FALLBACK_MS,
            fallback_token,
            function()
                return self:register_applicability_fallback()
            end
        )
    elseif state.native_bridge_ready ~= true then
        fallback = Result.ok(
            false,
            "unsafe_applicability_fallback_disabled",
            "dodge_applicability_fallback"
        )
        self.logger:emit("WARN", "dodge_applicability_fallback_disabled", {
            path = APPLICABILITY_HOOK.path,
            reason = "native_bridge_not_ready",
        })
    end
    if not fallback.ok then
        self:remove_native_bridge_callback()
        state.active = false
        return fallback
    end
    self.logger:emit("INFO", "dodge_counter_started", {
        chance = DodgePolicy.CHANCE,
        damage_boundary = NATIVE_DAMAGE_ROUTE,
        damage_boundary_mode = self.applicability_fallback_enabled == true
            and "NATIVE_READY_OR_DELAYED_FALLBACK"
            or "NATIVE_ONLY_FAIL_CLOSED",
        damage_boundary_phase = "native_pre_process",
        damage_transport = NATIVE_DAMAGE_TRANSPORT,
        decision_cache_ms = DECISION_CACHE_SECONDS * 1000,
        grenade_projectile_resolution = "DEFERRED_AFTER_HIT_REJECTION",
        grenade_projectile_class = GRENADE_PROJECTILE_CLASS,
        grenade_weapon_class = GRENADE_WEAPON_CLASS,
        grenade_begin_play_observer = self.grenade_diagnostics ~= nil
            and "TEST_PROFILE_DEFERRED" or "DISABLED",
        grenade_fuse_observer = self.grenade_diagnostics ~= nil
            and "TEST_PROFILE_DEFERRED" or "DISABLED",
        grenade_observers_result = self.grenade_diagnostics ~= nil
            and "TEST_PROFILE_NOT_LOADED_AT_SPLASH_SCREEN" or "DISABLED",
        grenade_launch_check_ms = 0,
        grenade_lifecycle_check_ms = self.grenade_diagnostics ~= nil
            and 150 or 0,
        grenade_speed = TUNING.grenade_speed,
        grenade_spawn_route = "BP_PalBulletCreator.CreateBullet+"
            .. "custom_grenade_weapon_cdo",
        native_bridge_callback = NATIVE_DECISION_CALLBACK,
        native_bridge_route_callback = NATIVE_ROUTE_CALLBACK,
        native_bridge_fallback_ms = NATIVE_BRIDGE_FALLBACK_MS,
        native_bridge_ready_callback = NATIVE_BRIDGE_READY_CALLBACK,
        native_damage_route = NATIVE_DAMAGE_ROUTE,
        dodge_action_left = DODGE_ACTION_LEFT,
        dodge_action_right = DODGE_ACTION_RIGHT,
        dodge_window_ms = DODGE_WINDOW_MS,
    })
    return Result.ok(true, "dodge_counter_started", "dodge_start")
end

function DodgeCounter:resolve_counter_target(operation)
    local combat = self.root.combat
    local route_operation = operation or "dodge_counter_target"
    if type(combat) ~= "table"
        or combat.target_verdict ~= "ALLOW"
        or combat.selected_target_object == nil
        or combat.selected_target_address == nil
        or combat.target_runtime_generation ~= self.root.runtime_generation
        or combat.target_actor_generation ~= self.root.actor_generation
        or combat.target_deployment_serial
            ~= self.root.deployment_serial
    then
        return Result.err(
            "VALIDATED_ENEMY_TARGET_UNAVAILABLE",
            "the current validated enemy target is unavailable",
            route_operation
        )
    end
    local target = combat.selected_target_object
    local valid = self.ue:is_valid(target)
    local address = self:stable_address(target, route_operation .. "_address")
    if not valid.ok
        or not address.ok
        or address.value ~= tostring(combat.selected_target_address)
        or address.value == tostring(self.root.zoe.actor_address)
    then
        return Result.err(
            "VALIDATED_ENEMY_TARGET_CHANGED",
            "the current validated enemy target changed or became stale",
            route_operation,
            { address = address }
        )
    end
    return Result.ok({
        actor = target,
        address = address.value,
    }, "validated_enemy_target", route_operation)
end

function DodgeCounter:build_safety_context(operation)
    local context = self.combat and self.combat.last_context
        or self.root.observation_context
    if type(context) ~= "table"
        or context.trainer == nil
        or context.zoe_actor == nil
    then
        return Result.err(
            "combat_identity_context_unavailable",
            "trainer or deployed Zoe is unavailable",
            operation
        )
    end
    local trainer_address = self:stable_address(
        context.trainer,
        operation .. "_trainer"
    )
    local zoe_address = self:stable_address(
        context.zoe_actor,
        operation .. "_zoe"
    )
    if not trainer_address.ok or not zoe_address.ok then
        return Result.err(
            "combat_identity_address_unavailable",
            "trainer or deployed Zoe address is unavailable",
            operation,
            { trainer = trainer_address, zoe = zoe_address }
        )
    end
    return Result.ok({
        active_party_pal_address = context.active_party_pal_address,
        trainer = context.trainer,
        trainer_address = trainer_address.value,
        zoe_address = zoe_address.value,
    }, "combat_identity_context", operation)
end

function DodgeCounter:resolve_attack_source(causer, receiver_address)
    local causer_address = self:stable_address(
        causer,
        "dodge_applicability_causer_address"
    )
    if not causer_address.ok or causer_address.value == receiver_address then
        return Result.err(
            "DIRECT_ATTACK_SOURCE_UNAVAILABLE",
            "the damage causer is missing or is Zoe herself",
            "dodge_applicability_source"
        )
    end

    local context = self:build_safety_context(
        "dodge_attack_source_identity"
    )
    if self.safety == nil or not context.ok then
        return Result.err(
            "DIRECT_ATTACK_SAFETY_UNAVAILABLE",
            context.message or "combat identity context is unavailable",
            "dodge_applicability_source"
        )
    end

    -- 지연 평가(1단계 최적화, BFS 순서 보존): 전수 수집 후 일괄 평가
    -- 대신 후보를 발견 즉시 판정해 첫 ALLOW 에서 탐색을 중단한다.
    -- 방문 순서가 종전과 같아 판정 결과는 불변이고, 흔한 경우(첫 후보
    -- ALLOW)의 GetInstigator/GetOwner 리플렉션 확장을 통째로 건너뛴다.
    local candidate_count = 0
    local seen = {}
    local function evaluate_candidate(candidate, route)
        if candidate == nil or not self.ue:is_valid(candidate).ok then
            return nil
        end
        local address = self:stable_address(
            candidate,
            "dodge_applicability_source_candidate"
        )
        if not address.ok
            or address.value == receiver_address
            or seen[address.value] == true
        then
            return nil
        end
        seen[address.value] = true
        candidate_count = candidate_count + 1
        local evaluated = self.safety:evaluate({
            target = candidate,
            target_address = address.value,
        }, context.value)
        local verdict = evaluated.ok and evaluated.value or nil
        if type(verdict) == "table" and verdict.verdict == "ALLOW" then
            return Result.ok({
                actor = candidate,
                address = address.value,
                causer = causer,
                causer_address = causer_address.value,
                route = "STRUCTURAL_ENEMY_CHAIN:" .. route,
            }, "direct_attack_source", "dodge_applicability_source", {
                safety = verdict,
            })
        end
        self:observe_applicability("SOURCE_CANDIDATE_REJECTED", {
            candidate_address = address.value,
            candidate_route = route,
            safety_reason = type(verdict) == "table"
                and verdict.reason or (evaluated.message or evaluated.code),
            safety_verdict = type(verdict) == "table"
                and verdict.verdict or "UNAVAILABLE",
        }, 5)
        return nil
    end

    local frontier = { { actor = causer, route = "CAUSER", depth = 0 } }
    local frontier_index = 1
    while frontier_index <= #frontier do
        local current = frontier[frontier_index]
        frontier_index = frontier_index + 1
        local resolved = evaluate_candidate(current.actor, current.route)
        if resolved ~= nil then
            return resolved
        end
        if current.depth < 4 then
            for _, method_name in ipairs({ "GetInstigator", "GetOwner" }) do
                local linked = self.ue:method_object(
                    current.actor,
                    method_name
                )
                if linked.ok then
                    frontier[#frontier + 1] = {
                        actor = linked.value,
                        route = current.route .. ">" .. method_name,
                        depth = current.depth + 1,
                    }
                end
            end
        end
    end

    local details = { candidate_count = candidate_count }
    if log_enabled(self.logger, "WARN") then
        details.causer = self.ue:describe_object(causer)
    end
    return Result.err(
        "DIRECT_ATTACK_SOURCE_UNAVAILABLE",
        "no structurally validated enemy owns the damage causer",
        "dodge_applicability_source",
        details
    )
end

function DodgeCounter:clock_now()
    local sampled = Result.call(
        "dodge_decision_cache_clock",
        self.clock,
        function(value)
            return type(value) == "number", "clock must return a number"
        end
    )
    if sampled.ok then
        return sampled.value
    end
    self.logger:result("WARN", "dodge_decision_cache_clock_failed", sampled)
    return nil
end

function DodgeCounter:prune_decision_cache(now)
    if type(now) ~= "number" then
        self.decision_cache = {}
        return
    end
    for key, entry in pairs(self.decision_cache) do
        if type(entry) ~= "table" or entry.expires_at < now then
            self.decision_cache[key] = nil
        end
    end
end

function DodgeCounter:decision_key(
    causer_address,
    receiver_address,
    _component,
    damage_info_address
)
    if damage_info_address ~= nil
        and tostring(damage_info_address) ~= ""
        and tostring(damage_info_address) ~= "none"
        and tostring(damage_info_address) ~= "0"
    then
        return "damage_info|" .. tostring(damage_info_address)
    end
    return table.concat({
        tostring(causer_address),
        tostring(receiver_address),
    }, "|")
end

function DodgeCounter:cache_decision(key, decision, now, attempt)
    if type(now) ~= "number" then
        return
    end
    self.decision_cache[key] = {
        attempt = attempt,
        decision = decision,
        expires_at = now + DECISION_CACHE_SECONDS,
    }
end

function DodgeCounter:is_rolling()
    return self.root.dodge_counter ~= nil
        and self.root.dodge_counter.state == DodgeCounter.STATES.ROLLING
        and self.root.dodge_counter.owner_count == 1
        and self.record ~= nil
end

function DodgeCounter:get_primitive_component_class()
    if self.primitive_component_class ~= nil
        and self.ue:is_valid(self.primitive_component_class).ok
    then
        return Result.ok(
            self.primitive_component_class,
            "cached_primitive_component_class",
            "dodge_bullet_collision_class"
        )
    end
    local class = self.ue:static_find(PRIMITIVE_COMPONENT_CLASS)
    if class.ok then
        self.primitive_component_class = class.value
    end
    return class
end

function DodgeCounter:for_each_component(array, callback, operation)
    if array == nil then
        return Result.err(
            "component_array_unavailable",
            "component array is nil",
            operation
        )
    end
    return Result.call(operation, function()
        if type(array) == "table" and type(array.ForEach) ~= "function" then
            for index, value in ipairs(array) do
                callback(index - 1, value)
            end
        else
            array:ForEach(function(index, element)
                local unwrapped = self.ue:unwrap_once(element)
                callback(index, unwrapped.ok and unwrapped.value or element)
            end)
        end
        return true
    end, exact_boolean)
end

function DodgeCounter:collect_owned_primitive_components(actor, primitive_class)
    local collected = {}
    local seen = {}
    local counts = {
        direct = 0,
        k2 = 0,
        method = 0,
    }

    local function add(component, route)
        if not self.ue:is_valid(component).ok then
            return false
        end
        local address = self:stable_address(
            component,
            "dodge_bullet_collision_component_address"
        )
        if not address.ok then
            return false
        end
        local key = tostring(address.value)
        if seen[key] ~= nil then
            return false
        end
        seen[key] = true
        counts[route] = (counts[route] or 0) + 1
        collected[#collected + 1] = {
            address = address.value,
            component = component,
            route = route,
        }
        return true
    end

    -- K2_GetComponentsByClass is the reflected Actor function, but some
    -- Palworld builds expose an empty transient return array to UE4SS. Keep it
    -- as the complete path and supplement it with Character-owned components.
    local queried = self.ue:method(
        actor,
        "K2_GetComponentsByClass",
        non_nil,
        primitive_class
    )
    local iterated = queried.ok and self:for_each_component(
        queried.value,
        function(_, component)
            add(component, "k2")
        end,
        "dodge_bullet_collision_component_iteration"
    ) or queried

    for _, member_name in ipairs({
        "Mesh",
        "CapsuleComponent",
        "RootComponent",
    }) do
        local member = self.ue:member(actor, member_name, non_nil)
        if member.ok then
            add(member.value, "direct")
        end
    end

    local first = self.ue:method_object(
        actor,
        "GetComponentByClass",
        primitive_class
    )
    if first.ok then
        add(first.value, "method")
    end

    if #collected == 0 then
        return Result.err(
            "bullet_collision_components_unavailable",
            "Zoe has no observable PrimitiveComponents",
            "dodge_bullet_collision_components",
            {
                component_query = queried,
                component_iteration = iterated,
            }
        )
    end
    return Result.ok(
        collected,
        "owned_primitive_components_collected",
        "dodge_bullet_collision_components",
        {
            component_query = queried,
            component_iteration = iterated,
            counts = counts,
        }
    )
end

function DodgeCounter:ignore_owned_bullet_collision(actor, actor_address)
    if self.bullet_collision_dirty_lease ~= nil
        or type(self.root.zoe) ~= "table"
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
    then
        return Result.err(
            "bullet_collision_context_quarantined",
            "a confirmed fresh Zoe context is required",
            "dodge_bullet_collision_ignore"
        )
    end
    if self.bullet_collision_snapshot ~= nil then
        return Result.err(
            "bullet_collision_snapshot_busy",
            "a previous dodge collision snapshot is still active",
            "dodge_bullet_collision_ignore"
        )
    end
    local class = self:get_primitive_component_class()
    if not class.ok then
        return class
    end
    local components = self:collect_owned_primitive_components(
        actor,
        class.value
    )
    if not components.ok then
        return components
    end
    local snapshot = {
        actor_address = tostring(actor_address),
        components = {},
    }
    local failure = nil
    for _, candidate in ipairs(components.value) do
        if failure == nil then
            local component = candidate.component
            local previous = self.ue:method(
                component,
                "GetCollisionResponseToChannel",
                function(value)
                    return type(value) == "number",
                        "collision response must be numeric"
                end,
                BULLET_COLLISION_CHANNEL
            )
            if not previous.ok then
                failure = previous
            else
                local changed = self.ue:method(
                    component,
                    "SetCollisionResponseToChannel",
                    nil,
                    BULLET_COLLISION_CHANNEL,
                    COLLISION_RESPONSE_IGNORE
                )
                local verified = self.ue:method(
                    component,
                    "GetCollisionResponseToChannel",
                    function(value)
                        return type(value) == "number"
                                and value == COLLISION_RESPONSE_IGNORE,
                            "Bullet collision channel was not ignored"
                    end,
                    BULLET_COLLISION_CHANNEL
                )
                if not changed.ok or not verified.ok then
                    failure = not changed.ok and changed or verified
                else
                    snapshot.components[#snapshot.components + 1] = {
                        address = candidate.address,
                        component = component,
                        response = previous.value,
                        route = candidate.route,
                    }
                end
            end
        end
    end
    self.bullet_collision_snapshot = snapshot
    if failure ~= nil or #snapshot.components == 0 then
        local restore = self:restore_owned_bullet_collision(
            "dodge_bullet_collision_setup_failed"
        )
        return Result.err(
            "bullet_collision_ignore_failed",
            failure and (failure.message or failure.code)
                or "Zoe has no observable PrimitiveComponents",
            "dodge_bullet_collision_ignore",
            { restore = restore }
        )
    end
    self.logger:emit("INFO", "dodge_bullet_collision_ignored", {
        actor_address = tostring(actor_address),
        channel = "ECC_GameTraceChannel2",
        component_count = #snapshot.components,
        direct_component_count = components.meta.counts
            and components.meta.counts.direct or 0,
        k2_component_count = components.meta.counts
            and components.meta.counts.k2 or 0,
        method_component_count = components.meta.counts
            and components.meta.counts.method or 0,
    })
    return Result.ok(
        #snapshot.components,
        "bullet_collision_ignored",
        "dodge_bullet_collision_ignore"
    )
end

function DodgeCounter:restore_owned_bullet_collision(reason)
    local snapshot = self.bullet_collision_snapshot
    self.bullet_collision_snapshot = nil
    if type(snapshot) ~= "table" then
        return Result.ok(
            false,
            "bullet_collision_snapshot_inactive",
            "dodge_bullet_collision_restore"
        )
    end
    local results = {}
    local relinquished = 0
    for _, entry in ipairs(snapshot.components or {}) do
        if self.ue:is_valid(entry.component).ok then
            local current = self.ue:method(
                entry.component,
                "GetCollisionResponseToChannel",
                function(value)
                    return type(value) == "number",
                        "collision response must be numeric"
                end,
                BULLET_COLLISION_CHANNEL
            )
            if not current.ok then
                results[#results + 1] = current
            elseif current.value ~= COLLISION_RESPONSE_IGNORE then
                -- An intervening change supersedes this snapshot. Do not
                -- restore over another mod's collision response.
                relinquished = relinquished + 1
            else
                local restored = self.ue:method(
                    entry.component,
                    "SetCollisionResponseToChannel",
                    nil,
                    BULLET_COLLISION_CHANNEL,
                    entry.response
                )
                local verified = self.ue:method(
                    entry.component,
                    "GetCollisionResponseToChannel",
                    function(value)
                        return type(value) == "number"
                                and value == entry.response,
                            "Bullet collision response was not restored"
                    end,
                    BULLET_COLLISION_CHANNEL
                )
                results[#results + 1] = restored
                results[#results + 1] = verified
            end
        end
    end
    local combined = Result.combine(
        "dodge_bullet_collision_restore",
        results
    )
    self.logger:emit(combined.ok and "INFO" or "ERROR",
        "dodge_bullet_collision_restored", {
            actor_address = snapshot.actor_address,
            channel = "ECC_GameTraceChannel2",
            component_count = #(snapshot.components or {}),
            relinquished = relinquished,
            reason = reason or "unspecified",
            restored = combined.ok == true,
        })
    return combined
end

-- Recall/UNKNOWN may run at the UObject destruction edge.  Convert the live
-- snapshot to plain addresses and numbers only; never validate or restore a
-- component here.  A confirmed fresh context owns the one safe repair attempt.
function DodgeCounter:capture_bullet_collision_dirty_lease(reason)
    local snapshot = self.bullet_collision_snapshot
    self.bullet_collision_snapshot = nil
    if type(snapshot) ~= "table"
        or self.bullet_collision_dirty_lease ~= nil
    then
        return false
    end
    local lease = {
        actor_address = snapshot.actor_address,
        deployment_serial = tonumber(self.root.deployment_serial),
        reason = reason or "owner_context_retired",
        response_override = COLLISION_RESPONSE_IGNORE,
        components = {},
    }
    for _, entry in ipairs(snapshot.components or {}) do
        if entry.address ~= nil and type(entry.response) == "number" then
            lease.components[#lease.components + 1] = {
                address = tostring(entry.address),
                response = entry.response,
            }
        end
    end
    if #lease.components > 0 then
        self.bullet_collision_dirty_lease = lease
        return true
    end
    return false
end

function DodgeCounter:authorize_context(context)
    local lease = self.bullet_collision_dirty_lease
    self.deployment_serial = tonumber(self.root.deployment_serial)
    self.recall_retired = false
    if type(lease) ~= "table" then
        return Result.ok(false, "bullet_collision_lease_absent",
            "dodge_context_authorize")
    end
    -- The lease is single-use.  Leaving it around would indefinitely block
    -- dodge work if a component was legitimately replaced while Zoe was away.
    self.bullet_collision_dirty_lease = nil
    local actor_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if type(context) ~= "table" or context.zoe_actor == nil
        or tostring(actor_address) ~= tostring(lease.actor_address)
    then
        return Result.ok(false, "bullet_collision_actor_changed",
            "dodge_context_authorize")
    end
    local class = self:get_primitive_component_class()
    if not class.ok then
        return Result.ok(false, "bullet_collision_class_unavailable",
            "dodge_context_authorize")
    end
    local components = self:collect_owned_primitive_components(
        context.zoe_actor,
        class.value
    )
    if not components.ok then
        return Result.ok(false, "bullet_collision_components_unavailable",
            "dodge_context_authorize")
    end
    local current_by_address = {}
    for _, candidate in ipairs(components.value) do
        current_by_address[tostring(candidate.address)] = candidate.component
    end
    local results = {}
    local restored = 0
    for _, entry in ipairs(lease.components or {}) do
        local component = current_by_address[tostring(entry.address)]
        if component ~= nil then
            local current = self.ue:method(
                component,
                "GetCollisionResponseToChannel",
                function(value)
                    return type(value) == "number",
                        "collision response must be numeric"
                end,
                BULLET_COLLISION_CHANNEL
            )
            if current.ok and current.value == lease.response_override then
                local changed = self.ue:method(
                    component,
                    "SetCollisionResponseToChannel",
                    nil,
                    BULLET_COLLISION_CHANNEL,
                    entry.response
                )
                results[#results + 1] = changed
                if changed.ok then
                    restored = restored + 1
                end
            end
        end
    end
    self.logger:emit("INFO", "dodge_dirty_collision_lease_resolved", {
        component_count = #(lease.components or {}),
        restored = restored,
    })
    if #results == 0 then
        return Result.ok(false, "bullet_collision_lease_not_owned",
            "dodge_context_authorize")
    end
    return Result.combine("dodge_context_authorize", results)
end

function DodgeCounter:verify_roll_instance(
    component,
    action,
    expected_action_address,
    operation
)
    local route_operation = operation or "dodge_verify_roll_instance"
    local component_valid = self.ue:is_valid(component)
    local action_valid = self.ue:is_valid(action)
    if not component_valid.ok or not action_valid.ok then
        return Result.err(
            "rolling_action_object_invalid",
            "the rolling action component or action instance is invalid",
            route_operation,
            { action = action_valid, component = component_valid }
        )
    end

    local action_address = self:stable_address(
        action,
        route_operation .. "_action"
    )
    if not action_address.ok then
        return action_address
    end
    if expected_action_address ~= nil
        and action_address.value ~= expected_action_address
    then
        return Result.err(
            "rolling_action_identity_changed",
            "the rolling action instance changed",
            route_operation,
            {
                actual_action_address = action_address.value,
                expected_action_address = expected_action_address,
            }
        )
    end

    local current = self.ue:method_object(component, "GetCurrentAction")
    if not current.ok then
        return Result.err(
            "rolling_action_current_unavailable",
            current.message or current.code,
            route_operation,
            { current = current }
        )
    end
    local current_address = self:stable_address(
        current.value,
        route_operation .. "_current"
    )
    if not current_address.ok
        or current_address.value ~= action_address.value
    then
        return Result.err(
            "rolling_action_not_current",
            "the returned rolling action is not the current owner action",
            route_operation,
            {
                action_address = action_address.value,
                current_address = current_address.ok
                    and current_address.value or nil,
            }
        )
    end

    local ended = self.ue:method(
        action,
        "IsEndAction",
        exact_boolean
    )
    if not ended.ok then
        return ended
    end
    if ended.value == true then
        return Result.err(
            "rolling_action_already_ended",
            "the returned rolling action has already ended",
            route_operation,
            { action_address = action_address.value }
        )
    end
    return Result.ok({
        action = action,
        action_address = action_address.value,
        current_action = current.value,
    }, "rolling_action_instance_active", route_operation)
end

function DodgeCounter:cancel_roll(record, operation)
    if type(record) ~= "table" or record.action_component == nil then
        return Result.ok(false, "rolling_action_cancel_noop", operation)
    end
    if record.action ~= nil then
        return self.ue:method(
            record.action_component,
            "CancelAction",
            nil,
            record.action
        )
    end
    return self.ue:method(
        record.action_component,
        "CancelActionByType",
        nil,
        record.action_type
    )
end

function DodgeCounter:prepare_roll_slot(component)
    local empty = self.ue:method(
        component,
        "ActionIsEmpty",
        exact_boolean
    )
    if not empty.ok then
        return empty
    end
    if empty.value == true then
        return Result.ok(
            false,
            "rolling_action_slot_empty",
            "dodge_prepare_roll_slot"
        )
    end

    local previous = self.ue:method_object(component, "GetCurrentAction")
    local cancelled = self.ue:method(
        component,
        "CancelAllAction",
        nil
    )
    if not cancelled.ok then
        return cancelled
    end
    local verified_empty = self.ue:method(
        component,
        "ActionIsEmpty",
        exact_boolean
    )
    if not verified_empty.ok or verified_empty.value ~= true then
        return Result.err(
            "rolling_action_slot_busy",
            "the previous owner action did not synchronously terminate",
            "dodge_prepare_roll_slot",
            {
                cancel = cancelled,
                empty_after_cancel = verified_empty,
                previous = previous,
            }
        )
    end
    if log_enabled(self.logger, "INFO") then
        local description = previous.ok
            and self.ue:describe_object(previous.value) or {}
        self.logger:emit("INFO", "dodge_owner_action_preempted", {
            previous_action_address = description.address,
            previous_action_class = description.class,
            previous_action_full_name = description.full_name,
            verification = "ACTION_COMPONENT_EMPTY",
        })
    end
    return Result.ok(
        true,
        "rolling_action_slot_preempted",
        "dodge_prepare_roll_slot"
    )
end

-- 구르기 즉사 시 반응 플래그를 진단한다(세션당 예산 6회).
-- 선행 true 는 스톡 액션이나 다른 모드가 소유할 수 있다. 현재 리스가
-- 없다는 사실만으로 고아라고 단정하지 않는다. 우리 값의 복구는
-- 소유 기록을 가진 헬기/살보의 release 및 dirty lease 경로가 맡는다.
function DodgeCounter:repair_orphaned_rolling_flag(actor)
    self.rolling_flag_probes = (self.rolling_flag_probes or 0) + 1
    if self.rolling_flag_probes > 6 then
        return
    end
    local heli = self.root.helicopter_service
    local heli_owns = heli ~= nil
        and type(heli.mounted_damage_reaction_lease) == "table"
    local salvo = self.root.missile_salvo_service
    local salvo_owns = salvo ~= nil and salvo.protection ~= nil
    local flag_value = "unreadable"
    pcall(function()
        local controller = unwrap(actor:GetController())
        if controller == nil then
            return
        end
        local ai_class = self.ue:static_find(
            "/Script/Pal.PalAIDamageReactionComponent"
        )
        if not ai_class.ok then
            return
        end
        local ai_read = self.ue:method_object(
            controller,
            "GetComponentByClass",
            ai_class.value
        )
        if not ai_read.ok then
            return
        end
        local current = unwrap(ai_read.value.IsIgnoreDamageRolling)
        flag_value = tostring(current)
    end)
    self.logger:emit("WARN", "dodge_rolling_flag_probe", {
        flag = flag_value,
        heli_lease = heli_owns,
        probe = self.rolling_flag_probes,
        repaired = false,
        salvo_window = salvo_owns,
    })
end

function DodgeCounter:begin_roll(actor, attacker, sample)
    local component = self.ue:method_object(actor, "GetActionComponent")
    if not component.ok then
        return component
    end
    local action_type = sample < (DodgePolicy.CHANCE * 0.5)
        and DODGE_ACTION_LEFT or DODGE_ACTION_RIGHT
    local direction = action_type == DODGE_ACTION_LEFT and "LEFT" or "RIGHT"
    local available = self.ue:method(
        component.value,
        "HasAction",
        exact_boolean,
        action_type
    )
    if not available.ok or available.value ~= true then
        return Result.err(
            "npc_dodge_action_unavailable",
            "Zoe does not have the selected NPC side-step action",
            "dodge_begin_roll",
            {
                action_type = action_type,
                direction = direction,
                lookup = available,
            }
        )
    end
    local prepared = self:prepare_roll_slot(component.value)
    if not prepared.ok then
        return prepared
    end
    local owner_action_preempted = prepared.value == true
    local action = self.ue:method_object(
        component.value,
        "PlayActionByType",
        attacker,
        action_type
    )
    if not action.ok then
        return action
    end
    local verified = self:verify_roll_instance(
        component.value,
        action.value,
        nil,
        "dodge_begin_roll"
    )
    if not verified.ok then
        self.ue:method(
            component.value,
            "CancelAction",
            nil,
            action.value
        )
        -- 2026-08-20 실게임: 헬기·살보 리스가 모두 해제된 상태에서도
        -- 구르기가 즉사(rolling_action_not_observed x23)했다. 유력
        -- 원인 후보였던 IsIgnoreDamageRolling 을 읽어 증거만 남긴다.
        -- 실패 자체는 값 소유권의 증거가 아니므로 타모드/스톡 값을
        -- 강제로 해제하지 않는다.
        self:repair_orphaned_rolling_flag(actor)
        return Result.err(
            "rolling_action_not_observed",
            verified.message or verified.code,
            "dodge_begin_roll",
            {
                action_type = action_type,
                direction = direction,
                dispatch_route = "NPC_ACTION_MAP",
                verification = verified,
            }
        )
    end
    if log_enabled(self.logger, "INFO") then
        local action_description = self.ue:describe_object(action.value)
        self.logger:emit("INFO", "dodge_roll_started", {
            action_class = action_description.class,
            action_full_name = action_description.full_name,
            action_address = verified.value.action_address,
            action_type = action_type,
            direction = direction,
            dispatch_route = "NPC_ACTION_MAP",
            dodge_window_ms = DODGE_WINDOW_MS,
            owner_action_preempted = owner_action_preempted,
        })
    end
    return Result.ok({
        action = action.value,
        action_address = verified.value.action_address,
        action_type = action_type,
        component = component.value,
        direction = direction,
        route = "NPC_ACTION_MAP",
    }, "rolling_action_observed", "dodge_begin_roll")
end

function DodgeCounter:observe_roll_active(record, operation)
    local token = self.root:validate_token(record and record.token)
    if not token.ok then
        return token
    end
    if self.record ~= record
        or self.root.dodge_counter.action_id ~= record.action_id
    then
        return Result.err(
            "stale_dodge_roll_observation",
            "the dodge action is no longer current",
            operation or "dodge_roll_active"
        )
    end
    local actor_valid = self.ue:is_valid(record.actor)
    local component_valid = self.ue:is_valid(record.action_component)
    local actor_address = self:stable_address(
        record.actor,
        operation or "dodge_roll_active_actor"
    )
    if not actor_valid.ok or not component_valid.ok or not actor_address.ok
        or actor_address.value ~= record.actor_address
    then
        return Result.err(
            "dodge_roll_object_stale",
            "the rolling actor or action component is stale",
            operation or "dodge_roll_active"
        )
    end
    local active = self:verify_roll_instance(
        record.action_component,
        record.action,
        record.action_address,
        operation or "dodge_roll_active"
    )
    if not active.ok then
        return active
    end
    return Result.ok(
        true,
        "dodge_roll_active_observed",
        operation or "dodge_roll_active"
    )
end

function DodgeCounter:validate_dodge_window(record, operation)
    local route_operation = operation or "dodge_window_active"
    local token = self.root:validate_token(record and record.token)
    if not token.ok then
        return token
    end
    if self.record ~= record
        or self.root.dodge_counter.action_id ~= record.action_id
        or self.root.dodge_counter.owner_count ~= 1
        or self.root.dodge_counter.state ~= DodgeCounter.STATES.ROLLING
    then
        return Result.err(
            "stale_dodge_window",
            "the fixed dodge window is no longer active",
            route_operation
        )
    end
    local actor_valid = self.ue:is_valid(record.actor)
    local component_valid = self.ue:is_valid(record.action_component)
    local actor_address = self:stable_address(
        record.actor,
        route_operation .. "_actor"
    )
    if not actor_valid.ok or not component_valid.ok or not actor_address.ok
        or actor_address.value ~= record.actor_address
    then
        return Result.err(
            "dodge_window_object_stale",
            "the actor owning the fixed dodge window is stale",
            route_operation,
            {
                actor = actor_valid,
                actor_address = actor_address,
                component = component_valid,
            }
        )
    end
    return Result.ok(
        true,
        "dodge_window_active",
        route_operation,
        { window_ms = DODGE_WINDOW_MS }
    )
end

function DodgeCounter:load_grenade_class()
    if self.core_asset_failure ~= nil then
        return self:block_core_asset_service(
            GRENADE_PROJECTILE_CLASS,
            "dodge_grenade_class"
        )
    end
    if self.bullet_class ~= nil and self.ue:is_valid(self.bullet_class).ok then
        return Result.ok(
            self.bullet_class,
            "cached_grenade_class",
            "dodge_grenade_class"
        )
    end
    local projectile_class = self.ue:static_find(GRENADE_PROJECTILE_CLASS)
    if not projectile_class.ok then
        return self:block_core_asset_service(
            GRENADE_PROJECTILE_CLASS,
            "dodge_grenade_class",
            projectile_class
        )
    end
    self.bullet_class = projectile_class.value
    if log_enabled(self.logger, "INFO") then
        local description = self.ue:describe_object(projectile_class.value)
        self.logger:emit("INFO", "dodge_grenade_projectile_resolved", {
            projectile_address = description.address,
            projectile_class = description.class,
            projectile_full_name = description.full_name,
            resolution_route = "DIRECT_COOKED_PROJECTILE_CLASS",
        })
    end
    return Result.ok(
        projectile_class.value,
        "grenade_projectile_direct_class",
        "dodge_grenade_class"
    )
end

function DodgeCounter:load_grenade_weapon()
    if self.core_asset_failure ~= nil then
        return self:block_core_asset_service(
            GRENADE_WEAPON_CLASS,
            "dodge_grenade_weapon"
        )
    end
    if self.grenade_weapon ~= nil
        and self.ue:is_valid(self.grenade_weapon).ok
    then
        return Result.ok(
            self.grenade_weapon,
            "cached_grenade_weapon_cdo",
            "dodge_grenade_weapon"
        )
    end
    local weapon_class = self.ue:static_find(GRENADE_WEAPON_CLASS)
    if not weapon_class.ok then
        return self:block_core_asset_service(
            GRENADE_WEAPON_CLASS,
            "dodge_grenade_weapon",
            weapon_class
        )
    end
    local weapon = self.ue:method_object(weapon_class.value, "GetCDO")
    if not weapon.ok then
        return weapon
    end
    self.grenade_weapon = weapon.value
    if log_enabled(self.logger, "INFO") then
        local description = self.ue:describe_object(weapon.value)
        self.logger:emit("INFO", "dodge_grenade_weapon_cdo_resolved", {
            weapon_address = description.address,
            weapon_class = description.class,
            weapon_full_name = description.full_name,
            used_for_equip = false,
            used_for_throw_action = false,
            usage = "PROJECTILE_INITIALIZATION_ONLY",
        })
    end
    return Result.ok(
        weapon.value,
        "grenade_weapon_cdo_resolved",
        "dodge_grenade_weapon"
    )
end

function DodgeCounter:load_grenade_explosion_class()
    if self.core_asset_failure ~= nil then
        return self:block_core_asset_service(
            GRENADE_EXPLOSION_CLASS,
            "dodge_grenade_explosion_class"
        )
    end
    if self.grenade_explosion_class ~= nil
        and self.ue:is_valid(self.grenade_explosion_class).ok
    then
        return Result.ok(
            self.grenade_explosion_class,
            "cached_grenade_explosion_class",
            "dodge_grenade_explosion_class"
        )
    end
    local explosion_class = self.ue:static_find(GRENADE_EXPLOSION_CLASS)
    if not explosion_class.ok then
        return self:block_core_asset_service(
            GRENADE_EXPLOSION_CLASS,
            "dodge_grenade_explosion_class",
            explosion_class
        )
    end
    self.grenade_explosion_class = explosion_class.value
    if log_enabled(self.logger, "INFO") then
        local description = self.ue:describe_object(explosion_class.value)
        self.logger:emit("INFO", "dodge_grenade_explosion_class_resolved", {
            explosion_class_address = description.address,
            explosion_class = description.class,
            explosion_class_full_name = description.full_name,
            resolution_route = "STOCK_NPC_GRENADE_EXPLOSION_CLASS",
        })
    end
    return Result.ok(
        explosion_class.value,
        "grenade_explosion_class_resolved",
        "dodge_grenade_explosion_class"
    )
end

function DodgeCounter:get_gameplay_statics()
    if self.gameplay_statics ~= nil
        and self.ue:is_valid(self.gameplay_statics).ok
    then
        return Result.ok(
            self.gameplay_statics,
            "cached_gameplay_statics",
            "dodge_grenade_gameplay_statics"
        )
    end
    local gameplay_statics = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    if not gameplay_statics.ok then
        return gameplay_statics
    end
    self.gameplay_statics = gameplay_statics.value
    return Result.ok(
        gameplay_statics.value,
        "gameplay_statics_resolved",
        "dodge_grenade_gameplay_statics"
    )
end

function DodgeCounter:install_grenade_observers()
    if self.grenade_diagnostics == nil then
        return Result.ok(
            false,
            "dodge_grenade_diagnostics_disabled",
            "dodge_grenade_observers"
        )
    end
    return self.grenade_diagnostics:install(self)
end

function DodgeCounter:get_bullet_creator()
    if self.core_asset_failure ~= nil then
        return self:block_core_asset_service(
            BULLET_CREATOR_CLASS,
            "dodge_bullet_creator"
        )
    end
    if self.bullet_creator ~= nil
        and self.ue:is_valid(self.bullet_creator).ok
    then
        return Result.ok(
            self.bullet_creator,
            "cached_bullet_creator",
            "dodge_bullet_creator"
        )
    end
    local class = self.ue:static_find(BULLET_CREATOR_CLASS)
    if not class.ok then
        return self:block_core_asset_service(
            BULLET_CREATOR_CLASS,
            "dodge_bullet_creator",
            class
        )
    end
    local creator = self.ue:method_object(class.value, "GetCDO")
    if creator.ok then
        self.bullet_creator = creator.value
    end
    return creator
end

function DodgeCounter:validate_enemy_actor(actor, expected_address, operation)
    if actor == nil or not self.ue:is_valid(actor).ok
        or self.safety == nil
        or self.combat == nil
    then
        return Result.err(
            "validated_enemy_unavailable",
            "enemy identity context is unavailable",
            operation
        )
    end
    local address = self:stable_address(actor, operation .. "_address")
    if not address.ok
        or (expected_address ~= nil
            and address.value ~= tostring(expected_address))
    then
        return Result.err(
            "validated_enemy_changed",
            "enemy address changed",
            operation
        )
    end
    local context = self:build_safety_context(operation .. "_identity")
    if not context.ok then
        return context
    end
    local evaluated = self.safety:evaluate({
        target = actor,
        target_address = address.value,
    }, context.value)
    if not evaluated.ok
        or type(evaluated.value) ~= "table"
        or evaluated.value.verdict ~= "ALLOW"
    then
        return Result.err(
            "validated_enemy_rejected",
            evaluated.ok and tostring(evaluated.value.reason)
                or tostring(evaluated.message or evaluated.code),
            operation,
            { safety = evaluated }
        )
    end
    return Result.ok({
        actor = actor,
        address = address.value,
        safety = evaluated.value,
    }, "validated_enemy", operation)
end

function DodgeCounter:read_actor_location(actor, operation)
    local location = self.ue:method(
        actor,
        "K2_GetActorLocation",
        non_nil
    )
    if not location.ok then
        return location
    end
    local vector = vector_components(location.value)
    if not vector.ok then
        return vector
    end
    return Result.ok({
        X = vector.values[1],
        Y = vector.values[2],
        Z = vector.values[3],
    }, "actor_location", operation)
end

function DodgeCounter:read_actor_bounds_center(actor, operation)
    local origin = { X = 0.0, Y = 0.0, Z = 0.0 }
    local extent = { X = 0.0, Y = 0.0, Z = 0.0 }
    local bounds = self.ue:method(
        actor,
        "GetActorBounds",
        nil,
        false,
        origin,
        extent,
        false
    )
    local center = vector_components(origin)
    if bounds.ok and center.ok then
        return Result.ok({
            X = center.values[1],
            Y = center.values[2],
            Z = center.values[3],
        }, "actor_bounds_center", operation)
    end
    return self:read_actor_location(actor, operation .. "_location_fallback")
end

function DodgeCounter:read_actor_velocity(actor, operation)
    local velocity = self.ue:method(actor, "GetVelocity", non_nil)
    if not velocity.ok then
        return Result.ok(
            { X = 0.0, Y = 0.0, Z = 0.0 },
            "actor_velocity_zero_fallback",
            operation
        )
    end
    local vector = vector_components(velocity.value)
    if not vector.ok then
        return Result.ok(
            { X = 0.0, Y = 0.0, Z = 0.0 },
            "actor_velocity_zero_fallback",
            operation
        )
    end
    return Result.ok({
        X = vector.values[1],
        Y = vector.values[2],
        Z = vector.values[3],
    }, "actor_velocity", operation)
end

function DodgeCounter:resolve_grenade_target(record)
    local attacker = self:validate_enemy_actor(
        record.attacker,
        record.attacker_address,
        "dodge_grenade_attacker_target"
    )
    if attacker.ok then
        local center = self:read_actor_bounds_center(
            attacker.value.actor,
            "dodge_grenade_attacker_center"
        )
        if center.ok then
            return Result.ok({
                actor = attacker.value.actor,
                address = attacker.value.address,
                location = center.value,
                route = "VALIDATED_ATTACKER",
            }, "grenade_target", "dodge_grenade_target")
        end
    end
    local selected = self:resolve_counter_target(
        "dodge_grenade_current_enemy"
    )
    if selected.ok then
        local validated = self:validate_enemy_actor(
            selected.value.actor,
            selected.value.address,
            "dodge_grenade_current_enemy_validation"
        )
        local center = validated.ok and self:read_actor_bounds_center(
            validated.value.actor,
            "dodge_grenade_current_enemy_center"
        ) or validated
        if validated.ok and center.ok then
            return Result.ok({
                actor = validated.value.actor,
                address = validated.value.address,
                location = center.value,
                route = "CURRENT_VALIDATED_ENEMY",
            }, "grenade_target", "dodge_grenade_target")
        end
    end
    if type(record.last_attacker_location) == "table" then
        return Result.ok({
            actor = nil,
            address = record.attacker_address,
            location = record.last_attacker_location,
            route = "LAST_ATTACKER_LOCATION",
        }, "grenade_target", "dodge_grenade_target")
    end
    return Result.err(
        "dodge_grenade_target_unavailable",
        "attacker, current enemy and last attacker position are unavailable",
        "dodge_grenade_target"
    )
end

function DodgeCounter:read_actor_hp(actor, operation)
    if actor == nil or self.safety == nil then
        return Result.err("target_hp_unavailable", "target is nil", operation)
    end
    local parameter = self.safety:get_parameter_component(actor)
    if not parameter.ok then
        return parameter
    end
    local hp = self.ue:method(parameter.value, "GetHP", non_nil)
    if not hp.ok then
        return hp
    end
    if type(hp.value) == "number" then
        return Result.ok(hp.value, "numeric_hp", operation)
    end
    local fixed = Result.call(operation .. "_fixed_point", function()
        return hp.value.Value
    end, function(value)
        return type(value) == "number", "fixed-point HP must be numeric"
    end)
    if fixed.ok then
        return Result.ok(fixed.value, "fixed_point_hp", operation)
    end
    return Result.err(
        "target_hp_unavailable",
        "GetHP did not return a numeric or fixed-point value",
        operation,
        { hp = hp, fixed = fixed }
    )
end

function DodgeCounter:load_grenade_visual_asset(
    cache_member,
    asset_path,
    object_path,
    operation
)
    if self.core_asset_failure ~= nil then
        return self:block_core_asset_service(object_path, operation)
    end
    local cached = self[cache_member]
    if cached ~= nil and self.ue:is_valid(cached).ok then
        return Result.ok(cached, "cached_grenade_visual_asset", operation)
    end
    local found = self.ue:static_find(object_path)
    if not found.ok then
        return self:block_core_asset_service(
            object_path,
            operation,
            found
        )
    end
    self[cache_member] = found.value
    if log_enabled(self.logger, "INFO") then
        local description = self.ue:describe_object(found.value)
        self.logger:emit("INFO", "dodge_grenade_visual_asset_resolved", {
            asset_path = asset_path,
            asset_address = description.address,
            asset_full_name = description.full_name,
            asset_role = cache_member,
            object_path = object_path,
        })
    end
    return Result.ok(found.value, "grenade_visual_asset_resolved", operation)
end

function DodgeCounter:verify_grenade_visual_object(
    observed,
    expected,
    role
)
    local expected_address = self.ue:address(expected)
    if not expected_address.ok then
        return Result.err(
            "dodge_grenade_visual_identity_unavailable",
            role .. " expected address could not be read",
            "dodge_grenade_visual_identity",
            {
                expected = expected_address,
                role = role,
            }
        )
    end

    -- UE4SS normally returns UObject values directly from UFunctions. Compare
    -- that value before probing for a parameter wrapper: ordinary UObjects can
    -- expose a non-callable member named `get`, so probing them first produces
    -- a false dispatch error on this Palworld/UE4SS build.
    local direct_address = self.ue:address(observed)
    if direct_address.ok
        and tostring(direct_address.value) == tostring(expected_address.value)
    then
        return Result.ok(true, "grenade_visual_identity_exact",
            "dodge_grenade_visual_identity", {
                address = tostring(direct_address.value),
                role = role,
                route = "DIRECT_UOBJECT",
                value = observed,
            })
    end

    -- A few native return paths instead expose a RemoteUnrealParam wrapper.
    -- Its GetAddress() is the parameter-storage address, not the contained
    -- UObject, so allow exactly one safe `get()` fallback after direct compare.
    local unwrapped = self.ue:unwrap_once(observed)
    local observed_addresses = {}
    if direct_address.ok then
        observed_addresses[#observed_addresses + 1] =
            tostring(direct_address.value)
    end
    if unwrapped.ok and unwrapped.value ~= nil then
        local unwrapped_address = self.ue:address(unwrapped.value)
        if unwrapped_address.ok then
            observed_addresses[#observed_addresses + 1] =
                tostring(unwrapped_address.value)
            if tostring(unwrapped_address.value)
                == tostring(expected_address.value)
            then
                return Result.ok(true, "grenade_visual_identity_exact",
                    "dodge_grenade_visual_identity", {
                        address = tostring(unwrapped_address.value),
                        role = role,
                        route = "REMOTE_PARAM_GET",
                        value = unwrapped.value,
                    })
            end
        end
    end

    return Result.err(
        "dodge_grenade_visual_identity_mismatch",
        role .. " differs from the Zoe visual asset",
        "dodge_grenade_visual_identity",
        {
            expected_address = tostring(expected_address.value),
            observed_addresses = table.concat(observed_addresses, ","),
            role = role,
            unwrap_code = unwrapped.code,
            unwrap_message = unwrapped.message,
        }
    )
end

function DodgeCounter:activate_grenade_visuals(bullet)
    local function component_member(candidates, operation)
        local failures = {}
        for _, name in ipairs(candidates) do
            local member = self.ue:member(bullet, name, non_nil)
            if member.ok and self.ue:is_valid(member.value).ok then
                return member, name
            end
            failures[#failures + 1] = member
        end
        return Result.err(
            "dodge_grenade_component_unavailable",
            table.concat(candidates, ",") .. " is not a valid UObject",
            operation,
            { failures = failures }
        ), "none"
    end
    local actor_hidden_for_setup = Result.ok(
        true,
        "grenade_hidden_before_visual_activation",
        "dodge_grenade_visual_activation"
    )
    local mesh, mesh_member = component_member({
        "StaticMesh",
        "StaticMeshComponent",
    }, "dodge_grenade_mesh_component")
    local mesh_hidden_for_setup = mesh.ok and self.ue:method(
        mesh.value,
        "SetVisibility",
        nil,
        false,
        true
    ) or mesh
    local grenade_mesh = self:load_grenade_visual_asset(
        "grenade_mesh",
        GRENADE_MESH_ASSET,
        GRENADE_MESH_OBJECT,
        "dodge_grenade_mesh_asset"
    )
    local grenade_material = self:load_grenade_visual_asset(
        "grenade_material",
        GRENADE_MATERIAL_ASSET,
        GRENADE_MATERIAL_OBJECT,
        "dodge_grenade_material_asset"
    )
    local mesh_applied = mesh.ok and grenade_mesh.ok and self.ue:method(
        mesh.value,
        "SetStaticMesh",
        nil,
        grenade_mesh.value
    ) or (not mesh.ok and mesh or grenade_mesh)
    local material_applied = mesh.ok and grenade_material.ok and self.ue:method(
        mesh.value,
        "SetMaterial",
        nil,
        0,
        grenade_material.value
    ) or (not mesh.ok and mesh or grenade_material)
    local observed_mesh = mesh.ok and self.ue:method_object(
        mesh.value,
        "GetStaticMesh"
    ) or mesh
    local mesh_readback_route = "GetStaticMesh"
    if mesh.ok and not observed_mesh.ok then
        -- In Palworld v1.0.2.101103 GetStaticMesh is exposed by UE4SS as a
        -- non-callable TrivialObject.  The reflected StaticMesh UPROPERTY is
        -- the authoritative readback for this component on that build.
        local mesh_property = self.ue:member(
            mesh.value,
            "StaticMesh",
            non_nil
        )
        if mesh_property.ok and self.ue:is_valid(mesh_property.value).ok then
            observed_mesh = Result.ok(
                mesh_property.value,
                "verified_static_mesh_property",
                "dodge_grenade_mesh_readback",
                { getter_failure = observed_mesh }
            )
            mesh_readback_route = "StaticMesh_PROPERTY"
        end
    end
    local observed_material = mesh.ok and self.ue:method_object(
        mesh.value,
        "GetMaterial",
        0
    ) or mesh
    local mesh_identity = observed_mesh.ok and grenade_mesh.ok
        and self:verify_grenade_visual_object(
            observed_mesh.value,
            grenade_mesh.value,
            "STATIC_MESH"
        ) or (not observed_mesh.ok and observed_mesh or grenade_mesh)
    local material_identity = observed_material.ok and grenade_material.ok
        and self:verify_grenade_visual_object(
            observed_material.value,
            grenade_material.value,
            "MATERIAL_SLOT_0"
        ) or (not observed_material.ok and observed_material or grenade_material)
    local identity = Result.combine("dodge_grenade_visual_identity", {
        actor_hidden_for_setup,
        mesh,
        mesh_hidden_for_setup,
        grenade_mesh,
        grenade_material,
        mesh_applied,
        material_applied,
        observed_mesh,
        observed_material,
        mesh_identity,
        material_identity,
    })
    if not identity.ok then
        if log_enabled(self.logger, "ERROR") then
            local observed_mesh_description = observed_mesh.ok
                and self.ue:describe_object(observed_mesh.value) or {}
            local observed_material_description = observed_material.ok
                and self.ue:describe_object(observed_material.value) or {}
            self.logger:emit("ERROR", "dodge_grenade_visual_identity_failed", {
                material_applied_code = material_applied.code,
                material_applied_message = material_applied.message,
                material_applied_return = tostring(material_applied.value),
                material_identity_code = material_identity.code,
                material_identity_message = material_identity.message,
                material_object = GRENADE_MATERIAL_OBJECT,
                mesh_member = mesh_member,
                mesh_applied_code = mesh_applied.code,
                mesh_applied_message = mesh_applied.message,
                mesh_applied_return = tostring(mesh_applied.value),
                mesh_identity_code = mesh_identity.code,
                mesh_identity_message = mesh_identity.message,
                mesh_object = GRENADE_MESH_OBJECT,
                mesh_readback_route = mesh_readback_route,
                observed_material_address =
                    observed_material_description.address,
                observed_material_full_name =
                    observed_material_description.full_name,
                observed_mesh_address = observed_mesh_description.address,
                observed_mesh_full_name = observed_mesh_description.full_name,
                reason = identity.message or identity.code,
            })
        end
        return Result.err(
            "dodge_grenade_visual_identity_failed",
            "the pooled projectile did not retain Zoe's mesh and material",
            "dodge_grenade_visual_activation",
            { identity = identity }
        )
    end
    if log_enabled(self.logger, "INFO") then
        local mesh_description = self.ue:describe_object(observed_mesh.value)
        local material_description =
            self.ue:describe_object(observed_material.value)
        self.logger:emit("INFO", "dodge_grenade_visual_identity_verified", {
            material_address = material_description.address,
            material_full_name = material_description.full_name,
            material_object = GRENADE_MATERIAL_OBJECT,
            mesh_address = mesh_description.address,
            mesh_full_name = mesh_description.full_name,
            mesh_member = mesh_member,
            mesh_object = GRENADE_MESH_OBJECT,
            mesh_readback_route = mesh_readback_route,
        })
    end

    local actor_visible = self.ue:method(
        bullet,
        "SetActorHiddenInGame",
        nil,
        false
    )
    local actor_collision = self.ue:method(
        bullet,
        "SetActorEnableCollision",
        nil,
        true
    )
    local effect, effect_member = component_member({
        "NS_SkillSign02",
        "NiagaraComponent",
    }, "dodge_grenade_effect_component")
    local mesh_visible = mesh.ok and self.ue:method(
        mesh.value,
        "SetVisibility",
        nil,
        true,
        true
    ) or mesh
    local mesh_unhidden = mesh.ok and self.ue:method(
        mesh.value,
        "SetHiddenInGame",
        nil,
        false,
        true
    ) or mesh
    -- NS_SkillSign02 is a large ground/radius telegraph, not a projectile
    -- trail.  A pooled instance may still be active; showing it during flight
    -- makes the whole radius slide across the ground with the grenade.
    -- Suppress it immediately and let the independently spawned explosion
    -- actor own the stationary detonation effect.
    local effect_hidden = effect.ok and self.ue:method(
        effect.value,
        "SetVisibility",
        nil,
        false,
        true
    ) or effect
    local effect_inactive = effect.ok and self.ue:method(
        effect.value,
        "Deactivate",
        nil
    ) or effect
    local mesh_verified = mesh.ok and self.ue:method(
        mesh.value,
        "IsVisible",
        function(value)
            return value == true, "grenade mesh is not visible"
        end
    ) or mesh
    local effect_verified = effect.ok and self.ue:method(
        effect.value,
        "IsVisible",
        function(value)
            return value == false,
                "grenade flight radius effect is still visible"
        end
    ) or effect
    local sphere, sphere_member = component_member({
        "SphereComp",
        "RootComponent",
        "Sphere",
    }, "dodge_grenade_collision_component")
    if not sphere.ok then
        sphere = self.ue:method_object(bullet, "K2_GetRootComponent")
        sphere_member = sphere.ok and "K2_GetRootComponent" or "none"
    end
    local sphere_collision = sphere.ok and self.ue:method(
        sphere.value,
        "SetCollisionEnabled",
        nil,
        3
    ) or sphere
    local results = {
        identity,
        actor_visible,
        actor_collision,
        mesh,
        mesh_visible,
        mesh_unhidden,
        effect,
        effect_hidden,
        effect_inactive,
        mesh_verified,
        effect_verified,
        sphere,
        sphere_collision,
    }
    local combined = Result.combine("dodge_grenade_visual_activation", results)
    if not combined.ok then
        local function result_code(result)
            return type(result) == "table"
                    and tostring(result.code or "unknown")
                or "missing_result"
        end
        self.logger:emit("WARN", "dodge_grenade_visual_activation_failed", {
            actor_collision = result_code(actor_collision),
            actor_visible = result_code(actor_visible),
            effect = result_code(effect),
            effect_hidden = result_code(effect_hidden),
            effect_inactive = result_code(effect_inactive),
            effect_member = effect_member,
            effect_verified = result_code(effect_verified),
            mesh = result_code(mesh),
            mesh_member = mesh_member,
            mesh_unhidden = result_code(mesh_unhidden),
            mesh_verified = result_code(mesh_verified),
            mesh_visible = result_code(mesh_visible),
            sphere = result_code(sphere),
            sphere_collision = result_code(sphere_collision),
            sphere_member = sphere_member,
        })
        return Result.err(
            "dodge_grenade_visibility_activation_failed",
            "pooled grenade mesh, flight-effect suppression or collision "
                .. "initialization failed",
            "dodge_grenade_visual_activation",
            { activation = combined }
        )
    end
    return Result.ok(true, "grenade_mesh_active_flight_radius_suppressed",
        "dodge_grenade_visual_activation", {
            flight_radius_effect_suppressed = true,
            material_object = GRENADE_MATERIAL_OBJECT,
            mesh_object = GRENADE_MESH_OBJECT,
            mesh_readback_route = mesh_readback_route,
            sphere_member = sphere_member,
            visual_identity_verified = true,
        })
end

function DodgeCounter:spawn_grenade(
    actor,
    actor_address,
    target_record,
    action_id
)
    local actor_location = self.ue:method(
        actor,
        "K2_GetActorLocation",
        non_nil
    )
    local transform = self.ue:method(actor, "GetTransform", non_nil)
    if not actor_location.ok
        or type(target_record) ~= "table"
        or type(target_record.location) ~= "table"
        or not transform.ok
    then
        return Result.err(
            "dodge_grenade_transform_unavailable",
            "actor or target transform is unavailable",
            "dodge_spawn_grenade"
        )
    end
    local origin = vector_components(actor_location.value)
    local target = vector_components(target_record.location)
    if not origin.ok or not target.ok then
        return not origin.ok and origin or target
    end
    local dx = target.values[1] - origin.values[1]
    local dy = target.values[2] - origin.values[2]
    local dz = target.values[3] - origin.values[3]
    local horizontal_from_actor = math.sqrt(dx * dx + dy * dy)
    if horizontal_from_actor <= 0.001 then
        return Result.err(
            "dodge_grenade_target_overlap",
            "attacker has no horizontal separation from Zoe",
            "dodge_spawn_grenade"
        )
    end
    local spawn_location = {
        X = origin.values[1]
            + (dx / horizontal_from_actor) * SPAWN_FORWARD_OFFSET,
        Y = origin.values[2]
            + (dy / horizontal_from_actor) * SPAWN_FORWARD_OFFSET,
        Z = origin.values[3] + SPAWN_HEIGHT_OFFSET,
    }
    local target_velocity = target_record.actor ~= nil
        and self:read_actor_velocity(
            target_record.actor,
            "dodge_grenade_target_velocity"
        )
        or Result.ok(
            { X = 0.0, Y = 0.0, Z = 0.0 },
            "static_last_position",
            "dodge_grenade_target_velocity"
        )
    local initial_launch_dx = target.values[1] - spawn_location.X
    local initial_launch_dy = target.values[2] - spawn_location.Y
    local initial_launch_dz = target.values[3] - spawn_location.Z
    local initial_distance = math.sqrt(
        initial_launch_dx * initial_launch_dx
            + initial_launch_dy * initial_launch_dy
            + initial_launch_dz * initial_launch_dz
    )
    local flight_seconds = math.max(
        GRENADE_MIN_FLIGHT_SECONDS,
        math.min(
            GRENADE_MAX_FLIGHT_SECONDS,
            initial_distance / TUNING.grenade_speed
        )
    )
    local predicted_target = {
        X = target.values[1] + target_velocity.value.X * flight_seconds,
        Y = target.values[2] + target_velocity.value.Y * flight_seconds,
        Z = target.values[3] + target_velocity.value.Z * flight_seconds,
    }
    local launch_dx = predicted_target.X - spawn_location.X
    local launch_dy = predicted_target.Y - spawn_location.Y
    local launch_dz = predicted_target.Z - spawn_location.Z
    local launch_horizontal = math.sqrt(
        launch_dx * launch_dx + launch_dy * launch_dy
    )
    if launch_horizontal <= 0.001 then
        return Result.err(
            "dodge_grenade_launch_solution_unavailable",
            "grenade launch distance is too small",
            "dodge_spawn_grenade"
        )
    end
    local world_velocity = {
        X = launch_dx / flight_seconds,
        Y = launch_dy / flight_seconds,
        Z = (launch_dz
            + 0.5 * GRENADE_GRAVITY * flight_seconds * flight_seconds)
            / flight_seconds,
    }
    local horizontal_speed = math.sqrt(
        world_velocity.X * world_velocity.X
            + world_velocity.Y * world_velocity.Y
    )
    local launch_pitch = math.deg(math.atan(
        world_velocity.Z,
        horizontal_speed
    ))
    local aim_solution = "PREDICTED_WORLD_VELOCITY"
    local rotation = {
        Pitch = launch_pitch,
        Roll = 0.0,
        Yaw = math.deg(math.atan(launch_dy, launch_dx)),
    }
    local adjusted_transform = Result.call(
        "dodge_grenade_spawn_transform",
        function()
            transform.value.Translation = spawn_location
            return transform.value
        end,
        non_nil
    )
    if not adjusted_transform.ok then
        return adjusted_transform
    end
    local grenade_class = self:load_grenade_class()
    local grenade_weapon = self:load_grenade_weapon()
    local creator = self:get_bullet_creator()
    if not grenade_class.ok then
        return grenade_class
    end
    if not grenade_weapon.ok then
        return grenade_weapon
    end
    if not creator.ok then
        return creator
    end
    if self.grenade_diagnostics ~= nil then
        local observers = self:install_grenade_observers()
        if not observers.ok then
            self.logger:result(
                "WARN",
                "dodge_grenade_observers_unavailable",
                observers,
                {
                    gameplay_continues = true,
                    observer_install_phase = "FIRST_COMBAT_GRENADE",
                }
            )
        end
    end
    local bullet = self.ue:method_object(
        creator.value,
        "CreateBullet",
        actor,
        grenade_weapon.value,
        grenade_class.value,
        adjusted_transform.value,
        1,
        actor,
        actor
    )
    if not bullet.ok then
        return bullet
    end
    local hidden_for_visual_setup = self.ue:method(
        bullet.value,
        "SetActorHiddenInGame",
        nil,
        true
    )
    if not hidden_for_visual_setup.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_visual_setup_hide_failed",
            "the pooled projectile could not be hidden before visual setup",
            "dodge_spawn_grenade",
            { hidden = hidden_for_visual_setup }
        )
    end
    -- Create the projectile directly without equipping or playing a throw
    -- action. The custom grenade weapon CDO is used only so Palworld applies
    -- the stock grenade lifetime, explosion, collision and damage setup.
    local instigator = Result.call(
        "dodge_grenade_set_instigator",
        function()
            bullet.value.Instigator = actor
            return bullet.value.Instigator
        end,
        non_nil
    )
    local ignored = self.ue:method(
        bullet.value,
        "RegisterIgnoreActor",
        nil,
        actor
    )
    local damage = self.ue:method(
        bullet.value,
        "SetWeaponDamage",
        nil,
        TUNING.grenade_damage
    )
    if not instigator.ok then
        self.logger:result(
            "WARN",
            "dodge_grenade_instigator_assignment_failed",
            instigator,
            {
                gameplay_continues = true,
                owner_is_zoe = true,
            }
        )
    end
    if not ignored.ok or not damage.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_initialization_failed",
            "grenade owner protection or damage setup failed",
            "dodge_spawn_grenade",
            { damage = damage, ignored = ignored, instigator = instigator }
        )
    end
    local positioned = self.ue:method(
        bullet.value,
        "K2_TeleportTo",
        exact_boolean,
        spawn_location,
        rotation
    )
    local positioned_location = self.ue:method(
        bullet.value,
        "K2_GetActorLocation",
        non_nil
    )
    if not positioned.ok or positioned.value ~= true
        or not positioned_location.ok
    then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_positioning_failed",
            "the initialized grenade could not be placed at Zoe",
            "dodge_spawn_grenade",
            { positioned = positioned, location = positioned_location }
        )
    end
    local positioned_components = vector_components(positioned_location.value)
    if not positioned_components.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return positioned_components
    end
    local actual_spawn_location = {
        X = positioned_components.values[1],
        Y = positioned_components.values[2],
        Z = positioned_components.values[3],
    }
    local position_error_x = actual_spawn_location.X - spawn_location.X
    local position_error_y = actual_spawn_location.Y - spawn_location.Y
    local position_error_z = actual_spawn_location.Z - spawn_location.Z
    local position_error = math.sqrt(
        position_error_x * position_error_x
            + position_error_y * position_error_y
            + position_error_z * position_error_z
    )
    if position_error > GRENADE_MAX_SPAWN_POSITION_ERROR then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_positioning_unverified",
            "the grenade was not created near Zoe",
            "dodge_spawn_grenade",
            { position_error = position_error }
        )
    end
    self.logger:emit("INFO", "dodge_grenade_positioned_at_zoe", {
        position_error = position_error,
        spawn_x = actual_spawn_location.X,
        spawn_y = actual_spawn_location.Y,
        spawn_z = actual_spawn_location.Z,
    })
    -- The creator can return an activated pooled projectile without running
    -- the grenade Blueprint's BeginPlay chain. Live tests proved that calling
    -- either the child or parent ubergraph manually does not start its latent
    -- fuse through UE4SS. Keep the projectile independent from Zoe's weapon
    -- and action state, then reproduce the stock parent grenade's three-second
    -- explosion spawn in a delayed game-thread callback.
    if log_enabled(self.logger, "INFO") then
        local finished_description = self.ue:describe_object(bullet.value)
        self.logger:emit("INFO", "dodge_grenade_creation_completed", {
            grenade_address = finished_description.address,
            grenade_class = finished_description.class,
            grenade_full_name = finished_description.full_name,
            initialization_route = "BP_PalBulletCreator.CreateBullet+"
                .. "custom_grenade_weapon_cdo+scheduled_direct_explosion",
            zoe_equipped_grenade = false,
            zoe_throw_action_started = false,
        })
    end
    local rotated = self.ue:method(
        bullet.value,
        "K2_SetActorRotation",
        exact_boolean,
        rotation,
        false
    )
    local movement = self.ue:member(
        bullet.value,
        "ProjectileMovement",
        non_nil
    )
    if not rotated.ok or not movement.ok
        or not self.ue:is_valid(movement.value).ok
    then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_initialization_failed",
            "spawned grenade initialization failed",
            "dodge_spawn_grenade"
        )
    end
    local visuals = self:activate_grenade_visuals(bullet.value)
    if not visuals.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return visuals
    end
    local intended_speed = math.sqrt(
        world_velocity.X * world_velocity.X
            + world_velocity.Y * world_velocity.Y
            + world_velocity.Z * world_velocity.Z
    )
    local velocity = Result.call(
        "dodge_grenade_world_velocity",
        function()
            movement.value.MaxSpeed = math.max(
                tonumber(movement.value.MaxSpeed) or 0.0,
                intended_speed * 1.10
            )
            movement.value.Velocity = world_velocity
            return movement.value.Velocity
        end,
        non_nil
    )
    local activated = self.ue:method(
        movement.value,
        "Activate",
        nil,
        true
    )
    local observed = self.ue:member(movement.value, "Velocity", non_nil)
    if not velocity.ok or not activated.ok or not observed.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_velocity_unobserved",
            "grenade velocity was not observable",
            "dodge_spawn_grenade"
        )
    end
    local moving = vector_components(observed.value)
    if not moving.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return moving
    end
    local speed = math.sqrt(
        moving.values[1] * moving.values[1]
            + moving.values[2] * moving.values[2]
            + moving.values[3] * moving.values[3]
    )
    if speed <= 1.0 then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_not_moving",
            "spawned grenade velocity is zero",
            "dodge_spawn_grenade"
        )
    end
    local final_target = target_record.actor ~= nil
        and self:validate_enemy_actor(
            target_record.actor,
            target_record.address,
            "dodge_grenade_final_target"
        )
        or Result.ok(nil, "last_position_target", "dodge_grenade_final_target")
    if not final_target.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return final_target
    end
    local bullet_address = self:stable_address(
        bullet.value,
        "dodge_grenade_address"
    )
    if not bullet_address.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return bullet_address
    end
    local events = self.grenade_diagnostics ~= nil
        and (self.grenade_blueprint_events[bullet_address.value] or {}) or {}
    local flight = {
        action_id = action_id,
        address = bullet_address.value,
        actor_address = tostring(actor_address),
        begin_play_observed = events.begin_play == true,
        bullet = bullet.value,
        fuse_observed = events.fuse == true,
        initialization_route = "BP_PalBulletCreator.CreateBullet+"
            .. "custom_grenade_weapon_cdo+scheduled_direct_explosion",
        aim_solution = aim_solution,
        predicted_target = predicted_target,
        flight_seconds = flight_seconds,
        impact_delay_ms = math.floor(flight_seconds * 1000 + 0.5),
        launch_pitch = launch_pitch,
        movement = movement.value,
        spawn_location = actual_spawn_location,
        speed = speed,
        target = target_record.actor,
        target_address = target_record.address,
        target_hp_before = self.grenade_diagnostics ~= nil
            and target_record.actor ~= nil
            and self:read_actor_hp(
                target_record.actor,
                "dodge_grenade_target_hp_before"
            ).value or nil,
        target_last_location = target_record.location,
        target_route = target_record.route,
        visibility_active = true,
        visual_identity_verified = visuals.meta.visual_identity_verified == true,
        visual_material_object = visuals.meta.material_object,
        visual_mesh_object = visuals.meta.mesh_object,
        flight_radius_effect_suppressed = true,
        world_velocity = world_velocity,
    }
    self.grenade_flights[bullet_address.value] = flight
    return Result.ok(
        flight,
        "dodge_grenade_launch_dispatched",
        "dodge_spawn_grenade",
        { aim_solution = aim_solution }
    )
end

function DodgeCounter:detonate_grenade(record, flight, attempt, trigger)
    if type(record) ~= "table"
        or (record.deployment_serial ~= nil
            and record.deployment_serial
                ~= tonumber(self.root.deployment_serial))
    then
        return Result.ok(
            false,
            "stale_grenade_deployment_noop",
            "dodge_grenade_detonation"
        )
    end
    if self.grenade_flights[flight.address] ~= flight then
        return Result.ok(
            false,
            "stale_grenade_detonation_noop",
            "dodge_grenade_detonation"
        )
    end
    if flight.detonated == true then
        return Result.ok(
            false,
            "grenade_already_detonated",
            "dodge_grenade_detonation"
        )
    end
    local bullet_valid = self.ue:is_valid(flight.bullet)
    local bullet_address = self:stable_address(
        flight.bullet,
        "dodge_grenade_detonation_address"
    )
    if not bullet_valid.ok or not bullet_address.ok
        or bullet_address.value ~= flight.address
    then
        return Result.ok(
            false,
            "grenade_projectile_already_retired",
            "dodge_grenade_detonation"
        )
    end
    local actor_address = self:stable_address(
        record.actor,
        "dodge_grenade_detonation_actor"
    )
    if not self.ue:is_valid(record.actor).ok
        or not actor_address.ok
        or actor_address.value ~= record.actor_address
    then
        return Result.err(
            "dodge_grenade_detonation_owner_changed",
            "Zoe changed before the grenade fuse expired",
            "dodge_grenade_detonation"
        )
    end
    local transform = self.ue:method(
        flight.bullet,
        "GetTransform",
        non_nil
    )
    local explosion_class = self:load_grenade_explosion_class()
    local gameplay_statics = self:get_gameplay_statics()
    if not transform.ok or not explosion_class.ok
        or not gameplay_statics.ok
    then
        return Result.err(
            "dodge_grenade_explosion_prerequisite_failed",
            "the grenade explosion transform or class is unavailable",
            "dodge_grenade_detonation",
            {
                explosion_class = explosion_class,
                gameplay_statics = gameplay_statics,
                transform = transform,
            }
        )
    end
    local deferred = self.ue:method_object(
        gameplay_statics.value,
        "BeginDeferredActorSpawnFromClass",
        flight.bullet,
        explosion_class.value,
        transform.value,
        1,
        record.actor
    )
    if not deferred.ok then
        return Result.err(
            "dodge_grenade_explosion_spawn_failed",
            "the stock NPC grenade explosion could not be deferred",
            "dodge_grenade_detonation",
            { deferred = deferred }
        )
    end
    local instigator = Result.call(
        "dodge_grenade_explosion_set_instigator",
        function()
            deferred.value.Instigator = record.actor
            return deferred.value.Instigator
        end,
        non_nil
    )
    if self.grenade_diagnostics ~= nil then
        local hp_before = flight.target ~= nil
            and self:read_actor_hp(
                flight.target,
                "dodge_grenade_target_hp_before_explosion"
            ) or Result.err(
                "target_hp_unavailable",
                "grenade has no live target actor",
                "dodge_grenade_target_hp_before_explosion"
            )
        if hp_before.ok then
            flight.target_hp_before_explosion = hp_before.value
        end
    end
    -- Configure the deferred explosion before FinishSpawningActor so its
    -- BeginPlay/damage pass cannot run with the stock zero/default power.
    local power = self.ue:method(
        deferred.value,
        "SetPower",
        nil,
        TUNING.grenade_damage,
        1.0,
        GRENADE_PVP_WEAPON_DAMAGE,
        GRENADE_PVP_BUILDING_DAMAGE,
        GRENADE_PVP_GUILD_PAL_DAMAGE,
        false
    )
    if not power.ok then
        self.ue:method(deferred.value, "K2_DestroyActor", nil)
        self.ue:method(flight.bullet, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_explosion_power_failed",
            "the stock NPC grenade explosion power was not initialized",
            "dodge_grenade_detonation",
            { power = power }
        )
    end
    local finished = self.ue:method_object(
        gameplay_statics.value,
        "FinishSpawningActor",
        deferred.value,
        transform.value
    )
    if not finished.ok then
        self.ue:method(deferred.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_explosion_finish_failed",
            "the stock NPC grenade explosion did not finish spawning",
            "dodge_grenade_detonation",
            { finished = finished, instigator = instigator }
        )
    end
    -- CreateBullet can return a pooled actor whose K2_DestroyActor request does
    -- not immediately invalidate the UObject. Retire every visible/interactive
    -- part explicitly before asking Palworld to return the projectile to its
    -- pool. This remains completely independent from Zoe's equipment/actions.
    local movement_stopped = self.ue:method(
        flight.movement,
        "StopMovementImmediately",
        nil
    )
    local movement_deactivated = self.ue:method(
        flight.movement,
        "Deactivate",
        nil
    )
    local collision_disabled = self.ue:method(
        flight.bullet,
        "SetActorEnableCollision",
        nil,
        false
    )
    local hidden_requested = self.ue:method(
        flight.bullet,
        "SetActorHiddenInGame",
        nil,
        true
    )
    local destroyed = self.ue:method(
        flight.bullet,
        "K2_DestroyActor",
        nil
    )
    -- K2_DestroyActor is the ownership boundary. Never inspect or invoke this
    -- projectile again: depending on Palworld's pool state, the UObject can be
    -- invalid immediately even when a later UE4SS IsValid probe appears safe.
    if destroyed.ok then
        flight.bullet = nil
        flight.movement = nil
        flight.projectile_reference_released = true
    end
    if not movement_stopped.ok
        or not movement_deactivated.ok
        or not collision_disabled.ok
        or not hidden_requested.ok
        or not destroyed.ok
    then
        return Result.err(
            "dodge_grenade_projectile_retire_failed",
            "the detonated grenade projectile could not be retired",
            "dodge_grenade_detonation",
            {
                collision_disabled = collision_disabled,
                destroyed = destroyed,
                hidden_requested = hidden_requested,
                movement_deactivated = movement_deactivated,
                movement_stopped = movement_stopped,
            }
        )
    end
    flight.retirement_dispatched = true
    flight.retirement = {
        collision_disabled = true,
        destroy_requested = true,
        hidden_requested = true,
        movement_deactivated = true,
        movement_stopped = true,
    }
    local state = self.root.dodge_counter
    if flight.fuse_observed ~= true then
        flight.fuse_observed = true
        state.grenade_fuses_observed = state.grenade_fuses_observed + 1
    end
    flight.detonated = true
    flight.detonation_trigger = trigger or "FUSE"
    flight.explosion = finished.value
    state.grenade_detonations = state.grenade_detonations + 1
    if log_enabled(self.logger, "DEBUG") then
        local explosion_description = self.ue:describe_object(finished.value)
        self.logger:emit("DEBUG", "dodge_grenade_detonated", {
            action_id = record.action_id,
            attempt = attempt,
            explosion_address = explosion_description.address,
            explosion_class = explosion_description.class,
            explosion_full_name = explosion_description.full_name,
            fuse_delay_ms = GRENADE_FUSE_MS,
            detonation_trigger = flight.detonation_trigger,
            grenade_address = flight.address,
            initialization_route = flight.initialization_route,
            projectile_collision_disabled = collision_disabled.ok,
            projectile_destroy_requested = true,
            projectile_hidden_requested = hidden_requested.ok,
            projectile_movement_deactivated = movement_deactivated.ok,
            projectile_movement_stopped = movement_stopped.ok,
            projectile_reference_released =
                flight.projectile_reference_released == true,
            post_destroy_object_dereferenced = false,
            zoe_equipped_grenade = false,
            zoe_throw_action_started = false,
        })
    end
    local post = self:schedule_grenade_post_detonation(
        record,
        flight,
        attempt
    )
    if not post.ok then
        return post
    end
    return Result.ok(
        finished.value,
        "dodge_grenade_detonated",
        "dodge_grenade_detonation",
        {
            collision_disabled = collision_disabled,
            destroyed = destroyed,
            hidden_requested = hidden_requested,
            instigator = instigator,
            movement_deactivated = movement_deactivated,
            movement_stopped = movement_stopped,
            power = power,
        }
    )
end

function DodgeCounter:schedule_grenade_post_detonation(
    record,
    flight,
    attempt
)
    local action_id = tostring(record.action_id)
    self.actions:cancel(
        GRENADE_DETONATION_KEY_PREFIX .. action_id,
        "grenade_detonated"
    )
    self.actions:cancel(
        GRENADE_SAFETY_KEY_PREFIX .. action_id,
        "grenade_detonated"
    )
    if self.grenade_diagnostics ~= nil then
        return self.grenade_diagnostics:schedule_post_detonation(
            self,
            record,
            flight,
            attempt
        )
    end
    self.grenade_flights[flight.address] = nil
    self.grenade_blueprint_events[flight.address] = nil
    return Result.ok(
        true,
        "dodge_grenade_production_tracking_released",
        "dodge_grenade_post_detonation"
    )
end

function DodgeCounter:schedule_grenade_observations(
    record,
    flight,
    attempt,
    sample
)
    local token = {
        action_id = record.action_id,
        actor_generation = record.token.actor_generation,
        deployment_serial = record.token.deployment_serial,
        runtime_generation = record.token.runtime_generation,
    }
    if flight.launch_verified ~= true then
        flight.launch_verified = true
        flight.direction_verified = true
        flight.visibility_verified = flight.visibility_active == true
        record.grenade_spawned = true
        local state = self.root.dodge_counter
        state.grenades_spawned = state.grenades_spawned + 1
        state.grenade_direction_verified =
            state.grenade_direction_verified + 1
        if flight.visibility_verified then
            state.grenade_visibility_verified =
                state.grenade_visibility_verified + 1
        end
        if flight.visual_identity_verified == true then
            state.grenade_visual_identity_verified =
                state.grenade_visual_identity_verified + 1
        end
        state.last_grenade_address = flight.address
    end
    local impact_delay_ms = math.max(
        math.floor(GRENADE_MIN_FLIGHT_SECONDS * 1000),
        math.min(
            math.floor(GRENADE_MAX_FLIGHT_SECONDS * 1000),
            tonumber(flight.impact_delay_ms)
                or math.floor(flight.flight_seconds * 1000 + 0.5)
        )
    )
    flight.impact_delay_ms = impact_delay_ms
    self.root.dodge_counter.grenade_impact_schedules =
        self.root.dodge_counter.grenade_impact_schedules + 1
    local impact = self.actions:schedule(
        GRENADE_DETONATION_KEY_PREFIX .. tostring(record.action_id),
        impact_delay_ms,
        token,
        function()
            return self:detonate_grenade(
                record,
                flight,
                attempt,
                "PREDICTED_IMPACT"
            )
        end
    )
    local safety = self.actions:schedule(
        GRENADE_SAFETY_KEY_PREFIX .. tostring(record.action_id),
        GRENADE_FUSE_MS,
        token,
        function()
            local result = self:detonate_grenade(
                record,
                flight,
                attempt,
                "SAFETY_FUSE"
            )
            if not result.ok then
                self:record_grenade_failure(record, attempt, result)
                self.grenade_flights[flight.address] = nil
                self.grenade_blueprint_events[flight.address] = nil
            end
            return result
        end
    )
    if log_enabled(self.logger, "DEBUG") then
        self.logger:emit("DEBUG", "dodge_grenade_impact_scheduled", {
            action_id = record.action_id,
            attempt = attempt,
            impact_delay_ms = impact_delay_ms,
            safety_delay_ms = GRENADE_FUSE_MS,
            target_address = flight.target_address,
        })
    end
    return Result.combine(
        "dodge_grenade_observation_schedule",
        { impact, safety }
    )
end

function DodgeCounter:record_grenade_failure(record, attempt, failure)
    local state = self.root.dodge_counter
    if failure.code == "dodge_core_asset_not_warmed" then
        -- block_core_asset_service already emitted the one world-scoped error.
        -- Avoid turning every later selected dodge into another WARN hot path.
        state.last_reason = failure.code
        return Result.ok(
            false,
            "dodge_grenade_service_blocked",
            "dodge_grenade_callback",
            { failure = failure }
        )
    end
    state.grenade_failures = state.grenade_failures + 1
    state.last_reason = failure.code
    self.logger:result("WARN", "dodge_grenade_failed", failure, {
        action_id = record.action_id,
        attempt = attempt,
        hit_already_rejected = true,
    })
    return Result.ok(
        false,
        "dodge_grenade_not_spawned",
        "dodge_grenade_callback",
        { failure = failure }
    )
end

function DodgeCounter:schedule_counter_grenade(record, attempt, sample)
    if self.root.asset_warmup ~= nil
        and self.root.asset_warmup.core_ready ~= true
        and self.root.asset_warmup.warmup_failed ~= true
        and self.root.asset_warmup.discovery_dormant ~= true
    then
        self.root.dodge_counter.grenade_core_block_skips =
            (self.root.dodge_counter.grenade_core_block_skips or 0) + 1
        return Result.ok(
            false,
            "dodge_grenade_assets_warming",
            "dodge_grenade_schedule"
        )
    end
    if self.core_asset_failure ~= nil then
        local state = self.root.dodge_counter
        state.grenade_core_block_skips =
            (state.grenade_core_block_skips or 0) + 1
        return Result.ok(
            false,
            "dodge_grenade_service_blocked",
            "dodge_grenade_schedule",
            { failure = self.core_asset_failure }
        )
    end
    if record.grenade_scheduled == true then
        return Result.ok(
            false,
            "dodge_grenade_already_scheduled",
            "dodge_grenade_schedule"
        )
    end
    local key = GRENADE_KEY_PREFIX .. tostring(record.action_id)
    record.grenade_scheduled = true
    record.pending_grenade_keys[key] = true
    self.pending_grenade_keys[key] = record
    local dispatch
    dispatch = function()
        record.pending_grenade_keys[key] = nil
        self.pending_grenade_keys[key] = nil
        if self.record ~= record
            or self.root.dodge_counter.action_id ~= record.action_id
            or (record.deployment_serial ~= nil
                and record.deployment_serial
                    ~= tonumber(self.root.deployment_serial))
            or record.actor_address ~= tostring(self.root.zoe.actor_address)
        then
            return Result.ok(false, "stale_dodge_grenade_noop",
                "dodge_grenade_callback")
        end
        local actor_address = self:stable_address(
            record.actor,
            "dodge_grenade_callback_actor"
        )
        if not self.ue:is_valid(record.actor).ok
            or not actor_address.ok
            or actor_address.value ~= record.actor_address
        then
            return self:record_grenade_failure(record, attempt, Result.err(
                "dodge_grenade_callback_identity_changed",
                "Zoe changed before grenade spawn",
                "dodge_grenade_callback"
            ))
        end
        local rolling = self:validate_dodge_window(
            record,
            "dodge_grenade_callback_window"
        )
        if not rolling.ok then
            return self:record_grenade_failure(record, attempt, rolling)
        end
        local target = self:resolve_grenade_target(record)
        if not target.ok then
            return self:record_grenade_failure(record, attempt, target)
        end
        record.grenade_spawn_attempts =
            (record.grenade_spawn_attempts or 0) + 1
        local grenade = self:spawn_grenade(
            record.actor,
            record.actor_address,
            target.value,
            record.action_id
        )
        if not grenade.ok then
            local live_projectile = false
            for _, flight in pairs(self.grenade_flights) do
                if type(flight) == "table"
                    and flight.detonated ~= true
                    and flight.bullet ~= nil
                then
                    live_projectile = true
                    break
                end
            end
            if record.grenade_spawn_attempts < 2
                and not live_projectile
                and grenade.code ~= "dodge_core_asset_not_warmed"
            then
                record.pending_grenade_keys[key] = true
                self.pending_grenade_keys[key] = record
                self.logger:emit("WARN", "dodge_grenade_spawn_retry", {
                    action_id = record.action_id,
                    attempt = attempt,
                    failure = grenade.code,
                    retry = 1,
                })
                return self.actions:schedule(
                    key,
                    GRENADE_SPAWN_DELAY_MS,
                    record.token,
                    dispatch
                )
            end
            return self:record_grenade_failure(record, attempt, grenade)
        end
        local observations = self:schedule_grenade_observations(
            record,
            grenade.value,
            attempt,
            sample
        )
        if not observations.ok then
            return self:record_grenade_failure(record, attempt, observations)
        end
        if log_enabled(self.logger, "DEBUG") then
            self.logger:emit("DEBUG", "dodge_grenade_launch_dispatched", {
                action_id = record.action_id,
                attempt = attempt,
                attacker_address = record.attacker_address,
                begin_play_observed =
                    grenade.value.begin_play_observed == true,
                defender_address = record.actor_address,
                grenade_address = grenade.value.address,
                grenade_speed = grenade.value.speed,
                hit_rejected = true,
                initialization_route = grenade.value.initialization_route,
                impact_delay_ms = grenade.value.impact_delay_ms,
                safety_delay_ms = GRENADE_FUSE_MS,
                launch_check_ms = 0,
                lifecycle_check_ms =
                    self.grenade_diagnostics ~= nil and 150 or 0,
                launch_verified = true,
                target_address = grenade.value.target_address,
                target_route = grenade.value.target_route,
                dodge_action = record.action_type,
                dodge_direction = record.direction,
                dodge_window_ms = DODGE_WINDOW_MS,
            })
        end
        return Result.ok(true, "dodge_grenade_launch_dispatched",
            "dodge_grenade_callback")
    end
    local scheduled = self.actions:schedule(
        key,
        GRENADE_SPAWN_DELAY_MS,
        record.token,
        dispatch
    )
    if not scheduled.ok then
        record.grenade_scheduled = false
        record.pending_grenade_keys[key] = nil
        self.pending_grenade_keys[key] = nil
        self:record_grenade_failure(record, attempt, scheduled)
        return scheduled
    end
    self.root.dodge_counter.grenades_scheduled =
        self.root.dodge_counter.grenades_scheduled + 1
    self.logger:emit("INFO", "dodge_grenade_scheduled_after_hit_rejection", {
        action_id = record.action_id,
        attacker_address = record.attacker_address,
        attempt = attempt,
        delay_ms = GRENADE_SPAWN_DELAY_MS,
        key = key,
        schedule_is_not_completion = true,
    })
    return Result.ok(
        key,
        "dodge_grenade_scheduled",
        "dodge_grenade_schedule",
        { dispatch = scheduled }
    )
end

function DodgeCounter:cancel_pending_grenades(reason)
    local keys = {}
    for key in pairs(self.pending_grenade_keys) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    local results = {}
    for _, key in ipairs(keys) do
        local record = self.pending_grenade_keys[key]
        self.pending_grenade_keys[key] = nil
        if type(record) == "table"
            and type(record.pending_grenade_keys) == "table"
        then
            record.pending_grenade_keys[key] = nil
        end
        results[#results + 1] = self.actions:cancel(
            key,
            reason or "dodge_grenade_cancel"
        )
    end
    return Result.combine("dodge_grenade_cancel_all", results)
end

function DodgeCounter:cancel_grenade_observations(reason)
    local action_ids = {}
    for _, flight in pairs(self.grenade_flights) do
        if type(flight) == "table" and flight.action_id ~= nil then
            action_ids[tostring(flight.action_id)] = true
        end
    end
    local results = {}
    for action_id in pairs(action_ids) do
        results[#results + 1] = self.actions:cancel(
            GRENADE_DETONATION_KEY_PREFIX .. action_id,
            reason or "dodge_grenade_observation_cancel"
        )
        results[#results + 1] = self.actions:cancel(
            GRENADE_SAFETY_KEY_PREFIX .. action_id,
            reason or "dodge_grenade_observation_cancel"
        )
        if self.grenade_diagnostics ~= nil then
            results[#results + 1] = self.grenade_diagnostics:cancel_actions(
                self,
                action_id,
                reason or "dodge_grenade_observation_cancel"
            )
        end
    end
    self.grenade_flights = {}
    self.grenade_blueprint_events = {}
    return Result.combine("dodge_grenade_observation_cancel_all", results)
end

function DodgeCounter:schedule_dodge_window(record)
    return self.actions:schedule(
        DODGE_WINDOW_KEY,
        DODGE_WINDOW_MS,
        record.token,
        function()
            return self:expire_dodge_window(record)
        end
    )
end

function DodgeCounter:finish(terminal, reason)
    local state = self.root.dodge_counter
    local record = self.record
    if record == nil then
        return Result.ok(false, "dodge_counter_not_active", "dodge_finish")
    end
    local cancelled = self.actions:cancel(
        DODGE_WINDOW_KEY,
        reason or terminal
    )
    local grenades_cancelled = self:cancel_pending_grenades(
        reason or terminal
    )
    local collision_restored = self:restore_owned_bullet_collision(
        reason or terminal
    )
    state.last_terminal = terminal
    state.last_reason = reason or "unspecified"
    state.action_id = nil
    state.owner = nil
    state.owner_count = 0
    state.state = DodgeCounter.STATES.DORMANT
    self.record = nil
    self.decision_cache = {}
    self.logger:emit("INFO", "dodge_counter_terminal", {
        action_id = record.action_id,
        grenade_spawned = record.grenade_spawned == true,
        reason = state.last_reason,
        dodge_action = record.action_type,
        dodge_direction = record.direction,
        dodge_window_ms = DODGE_WINDOW_MS,
        terminal = terminal,
    })
    -- A missile salvo defers its next shot while the roll is active. Wake the
    -- cached transition from this terminal edge so the salvo observer never
    -- needs a dodge-state poll and cannot be stranded by a shot/dodge race.
    local transition_wake = Result.ok(
        false,
        "no_post_dodge_weapon_transition",
        "dodge_finish_transition_wake"
    )
    local transition_active = false
    if type(self.root.is_transition_active) == "function" then
        local observed = Result.call(
            "dodge_finish_transition_active",
            function()
                return self.root:is_transition_active()
            end,
            exact_boolean
        )
        transition_active = observed.ok == true and observed.value == true
    end
    if transition_active
        and type(self.root.schedule_service_observation) == "function"
    then
        transition_wake = self.root:schedule_service_observation(0)
    end
    return Result.combine("dodge_finish", {
        cancelled,
        grenades_cancelled,
        collision_restored,
        transition_wake,
    })
end

-- Helicopter approach and boarding must not inherit a character roll selected
-- on the preceding damage boundary. This keeps the dodge service installed;
-- it only closes the current action and its exact temporary leases.
function DodgeCounter:cancel_for_helicopter(reason)
    local operation = reason or "helicopter_session_started"
    local state = self.root.dodge_counter
    self.pending_start_context = nil
    self.last_start_result = nil
    self.decision_cache = {}

    local results = {}
    if self.record ~= nil then
        results[#results + 1] = self:cancel_roll(
            self.record,
            operation
        )
        results[#results + 1] = self:finish(
            "CANCELLED",
            operation
        )
    else
        results[#results + 1] = self.actions:cancel(
            DODGE_WINDOW_KEY,
            operation
        )
        results[#results + 1] = self:cancel_pending_grenades(operation)
        results[#results + 1] = self:restore_owned_bullet_collision(
            operation
        )
        state.action_id = nil
        state.owner = nil
        state.owner_count = 0
        state.state = DodgeCounter.STATES.DORMANT
        state.last_terminal = "CANCELLED"
        state.last_reason = operation
    end
    self.logger:emit("INFO", "dodge_cancelled_for_helicopter", {
        reason = operation,
        service_remains_active = state.active == true,
    })
    return Result.combine("dodge_cancel_for_helicopter", results)
end

function DodgeCounter:expire_dodge_window(record)
    if self.record ~= record
        or self.root.dodge_counter.action_id ~= record.action_id
    then
        return Result.ok(
            false,
            "stale_dodge_window_noop",
            "dodge_window_expire"
        )
    end
    local window = self:validate_dodge_window(
        record,
        "dodge_window_expire"
    )
    if not window.ok then
        return self:finish("CANCELLED", window.code)
    end
    local action = self:verify_roll_instance(
        record.action_component,
        record.action,
        record.action_address,
        "dodge_window_expire_action"
    )
    local cancelled = Result.ok(
        false,
        "dodge_action_already_finished",
        "dodge_window_expire"
    )
    if action.ok then
        cancelled = self:cancel_roll(record, "dodge_window_expired")
    end
    self.logger:emit("INFO", "dodge_window_expired", {
        action_id = record.action_id,
        action_still_active = action.ok == true,
        action_type = record.action_type,
        direction = record.direction,
        window_ms = DODGE_WINDOW_MS,
    })
    local finished = self:finish("COMPLETED", "DODGE_WINDOW_EXPIRED")
    return Result.combine("dodge_window_expire", { cancelled, finished })
end

function DodgeCounter:mark_boundary_proven(receiver_address)
    local state = self.root.dodge_counter
    if state.applicability_boundary_proven == true then
        return
    end
    state.applicability_boundary_proven = true
    state.applicability_boundary_proof_events =
        state.applicability_boundary_proof_events + 1
    state.damage_boundary_proven = true
    state.damage_boundary_proof_events = state.damage_boundary_proof_events + 1
    self.logger:emit("INFO", "applicability_boundary_proven", {
        boundary = APPLICABILITY_HOOK.path,
        exact_zoe = true,
        functional_same_hit = true,
        original_return = true,
        receiver_address = receiver_address,
        return_override_supported = true,
    })
end

function DodgeCounter:mark_native_boundary_proven(receiver_address)
    local state = self.root.dodge_counter
    if state.native_bridge_boundary_proven == true then
        return
    end
    state.native_bridge_boundary_proven = true
    state.native_bridge_boundary_proof_events =
        state.native_bridge_boundary_proof_events + 1
    state.damage_boundary_proven = true
    state.damage_boundary_proof_events = state.damage_boundary_proof_events + 1
    self.logger:emit("INFO", "native_damage_boundary_proven", {
        boundary = NATIVE_DAMAGE_ROUTE,
        exact_zoe = true,
        receiver_address = receiver_address,
        rejection_mode = "SKIP_ORIGINAL_BEFORE_DAMAGE_PIPELINE",
    })
end

function DodgeCounter:bump_boundary_metric(boundary, metric)
    local state = self.root.dodge_counter
    if type(boundary) == "table" and boundary.kind == "NATIVE" then
        local native_names = {
            active_roll_rejections = "native_bridge_active_roll_rejections",
            duplicate_checks = "native_bridge_duplicate_checks",
            overrides = "native_bridge_rejections",
            pass_through = "native_bridge_pass_through",
        }
        local field = native_names[metric]
        if field ~= nil then
            state[field] = state[field] + 1
        end
        return
    end
    local field = "applicability_" .. tostring(metric)
    if state[field] ~= nil then
        state[field] = state[field] + 1
    end
end

function DodgeCounter:reject_hit_during_active_roll(
    receiver_address,
    key,
    now,
    cached,
    boundary
)
    local state = self.root.dodge_counter
    local record = self.record
    if state.owner_count ~= 1 or type(record) ~= "table" then
        return nil
    end
    if record.actor_address ~= receiver_address
        or record.runtime_generation ~= self.root.runtime_generation
        or record.actor_generation ~= self.root.actor_generation
        or (record.deployment_serial ~= nil
            and record.deployment_serial
                ~= tonumber(self.root.deployment_serial))
        or record.action_id ~= state.action_id
    then
        if record.deployment_serial ~= nil
            and record.deployment_serial
                ~= tonumber(self.root.deployment_serial)
        then
            self:on_zoe_recalled({
                active = false,
                deployment_serial = tonumber(self.root.deployment_serial),
                reason = "stale_deployment",
            })
            return nil
        end
        self:finish("CANCELLED", "DODGE_ACTION_BUSY_STALE")
        return nil
    end
    local rolling = self:validate_dodge_window(
        record,
        "dodge_active_window_hit_gate"
    )
    if not rolling.ok then
        self:finish("CANCELLED", rolling.code)
        return nil
    end
    if cached == nil or cached.decision ~= "REJECT" then
        state.damage_ignored = state.damage_ignored + 1
        self:bump_boundary_metric(boundary, "active_roll_rejections")
        self:cache_decision(key, "REJECT", now, state.attempts)
    else
        self:bump_boundary_metric(boundary, "duplicate_checks")
    end
    self:bump_boundary_metric(boundary, "overrides")
    state.last_reason = "ACTIVE_ROLL_HIT_REJECTED"
    return false
end

function DodgeCounter:start_selected_dodge(
    receiver,
    receiver_address,
    source,
    attempt,
    sample,
    key,
    now,
    boundary
)
    local state = self.root.dodge_counter
    -- 구르기 연출 쿨다운: 무효화 판정과 무관하게 연출 빈도만 상한한다.
    if type(state.last_roll_started_at) == "number"
        and type(now) == "number"
        and now - state.last_roll_started_at
            < ROLL_PRESENTATION_COOLDOWN_SECONDS
    then
        state.rolls_skipped_cooldown = state.rolls_skipped_cooldown + 1
        return Result.err(
            "dodge_roll_skipped_cooldown",
            "roll presentation is rate-limited",
            "dodge_start_selected"
        )
    end
    local rolled = self:begin_roll(receiver, source.actor, sample)
    if not rolled.ok then
        return rolled
    end
    local attacker_location = self:read_actor_bounds_center(
        source.actor,
        "dodge_last_attacker_location"
    )
    local action_id = self.root:next_action_id()
    local record = {
        action = rolled.value.action,
        action_address = rolled.value.action_address,
        action_type = rolled.value.action_type,
        action_component = rolled.value.component,
        action_id = action_id,
        actor = receiver,
        actor_address = receiver_address,
        actor_generation = self.root.actor_generation,
        deployment_serial = tonumber(self.root.deployment_serial),
        attacker = source.actor,
        attacker_address = source.address,
        causer_address = source.causer_address,
        damage_transport = boundary and boundary.transport
            or "APPLICABLE_DAMAGE_BOOL",
        grenade_scheduled = false,
        grenade_spawned = false,
        last_attacker_location = attacker_location.ok
            and attacker_location.value or nil,
        pending_grenade_keys = {},
        direction = rolled.value.direction,
        roll_route = rolled.value.route,
        runtime_generation = self.root.runtime_generation,
        token = {
            action_id = action_id,
            actor_generation = self.root.actor_generation,
            deployment_serial = tonumber(self.root.deployment_serial),
            runtime_generation = self.root.runtime_generation,
        },
    }
    self.record = record
    self.recall_retired = false
    state.action_id = action_id
    state.owner = "DODGE_COUNTER"
    state.owner_count = 1
    state.rolls_started = state.rolls_started + 1
    if type(now) == "number" then
        state.last_roll_started_at = now
    end
    state.state = DodgeCounter.STATES.ROLLING

    local rolling = self:observe_roll_active(
        record,
        "dodge_initial_before_hit_rejection"
    )
    if not rolling.ok then
        self:cancel_roll(record, "dodge_initial_verification_failed")
        self:finish("FAILED", rolling.code)
        return rolling
    end
    local collision = self:ignore_owned_bullet_collision(
        receiver,
        receiver_address
    )
    if not collision.ok then
        self:cancel_roll(record, "dodge_bullet_collision_setup_failed")
        self:finish("FAILED", collision.code)
        return collision
    end
    local scheduled_roll = self:schedule_dodge_window(record)
    if not scheduled_roll.ok then
        self:cancel_roll(record, "dodge_window_schedule_failed")
        self:finish("FAILED", scheduled_roll.code)
        return scheduled_roll
    end

    state.damage_ignored = state.damage_ignored + 1
    state.last_reason = "DODGE_HIT_REJECTED"
    self:cache_decision(key, "REJECT", now, attempt)
    local grenade = self:schedule_counter_grenade(record, attempt, sample)
    if type(self.root.queue_voice_event) == "function" then
        local voice = self.root:queue_voice_event(
            "dodge_counter",
            { rolls_started = state.rolls_started },
            "dodge_roll_started"
        )
        if not voice.ok then
            self.logger:result(
                "WARN",
                "voice_dodge_event_failed",
                voice
            )
        end
    end
    self.logger:emit("INFO", "dodge_hit_rejected_before_damage_pipeline", {
        action_id = action_id,
        attacker_address = source.address,
        attempt = attempt,
        causer_address = source.causer_address,
        grenade_scheduled = grenade.ok == true,
        receiver_address = receiver_address,
        return_override = boundary ~= nil
            and boundary.kind == "NATIVE"
            and "NATIVE_SKIP_ORIGINAL" or false,
        rejection_mode = boundary and boundary.rejection_mode
            or "RETURN_FALSE",
        roll_active = true,
        dodge_action = record.action_type,
        dodge_direction = record.direction,
        dodge_window_ms = DODGE_WINDOW_MS,
        route = boundary and boundary.route or APPLICABILITY_HOOK.route,
        transport = boundary and boundary.transport
            or "APPLICABLE_DAMAGE_BOOL",
    })
    return Result.ok(
        false,
        "dodge_hit_rejected",
        "dodge_start_selected",
        { dodge_window = scheduled_roll, grenade = grenade }
    )
end

-- Stable internal bridge contract. The hit context is prepared by
-- dispatch_start_dodge so native code only needs to supply Zoe and the causer.
function DodgeCounter:start_dodge(zoe, causer)
    local context = self.pending_start_context
    if type(context) ~= "table" then
        self.last_start_result = Result.err(
            "dodge_start_context_unavailable",
            "start_dodge must be called for a currently evaluated direct hit",
            "dodge_start_dodge"
        )
        return false
    end
    local zoe_address = self:stable_address(zoe, "dodge_start_dodge_zoe")
    local causer_address = self:stable_address(
        causer,
        "dodge_start_dodge_causer"
    )
    if not zoe_address.ok
        or not causer_address.ok
        or zoe_address.value ~= context.receiver_address
        or causer_address.value ~= context.source.address
    then
        self.last_start_result = Result.err(
            "dodge_start_identity_changed",
            "Zoe or the direct-hit causer changed before the roll started",
            "dodge_start_dodge",
            { causer = causer_address, zoe = zoe_address }
        )
        return false
    end
    self.last_start_result = self:start_selected_dodge(
        zoe,
        context.receiver_address,
        context.source,
        context.attempt,
        context.sample,
        context.key,
        context.now,
        context.boundary
    )
    return self.last_start_result.ok == true
end

function DodgeCounter:dispatch_start_dodge(context)
    if self.pending_start_context ~= nil then
        return Result.err(
            "dodge_start_reentrant",
            "another dodge start is already being evaluated",
            "dodge_dispatch_start"
        )
    end
    self.pending_start_context = context
    self.last_start_result = nil
    local called, started = pcall(
        self.start_dodge,
        self,
        context.receiver,
        context.source.actor
    )
    self.pending_start_context = nil
    if not called then
        return Result.err(
            "dodge_start_exception",
            tostring(started),
            "dodge_dispatch_start"
        )
    end
    if started == true
        and type(self.last_start_result) == "table"
        and self.last_start_result.ok == true
    then
        return self.last_start_result
    end
    if type(self.last_start_result) == "table" then
        return self.last_start_result
    end
    return Result.err(
        "dodge_start_failed",
        "start_dodge returned false without a detailed result",
        "dodge_dispatch_start"
    )
end

function DodgeCounter:handle_direct_hit(
    receiver,
    receiver_address,
    source,
    component,
    boundary
)
    local state = self.root.dodge_counter
    if self.root.helicopter_service ~= nil
        and type(self.root.helicopter_service.is_session_active) == "function"
        and self.root.helicopter_service:is_session_active()
    then
        state.last_reason = "HELICOPTER_MOUNT_DAMAGE_PASSTHROUGH"
        self:bump_boundary_metric(boundary, "pass_through")
        return false
    end
    -- 살보 보호 창(사용자 지정 설계): 런처를 든 동안 회피는 양보한다.
    -- 슈퍼아머+피해 50%가 그 대가를 지불하며, 굴림·반격 수류탄이 살보
    -- 몽타주와 겹치던 상태 충돌(2026-08-20 00:49 크래시)을 제거한다.
    if self.root.missile_salvo_service ~= nil
        and type(self.root.missile_salvo_service.is_protection_window)
            == "function"
        and self.root.missile_salvo_service:is_protection_window()
    then
        state.last_reason = "MISSILE_SALVO_PROTECTION_PASSTHROUGH"
        self:bump_boundary_metric(boundary, "pass_through")
        return false
    end
    local key = self:decision_key(
        source.causer_address,
        receiver_address,
        component,
        boundary and boundary.damage_info_address or nil
    )
    local now = self:clock_now()
    self:prune_decision_cache(now)
    local cached = self.decision_cache[key]

    state.damage_callbacks = state.damage_callbacks + 1
    if type(self.root.queue_voice_event) == "function" then
        local voice = self.root:queue_voice_event(
            "hurt",
            { damage_callbacks = state.damage_callbacks },
            "direct_damage_callback"
        )
        if not voice.ok then
            self.logger:result(
                "WARN",
                "voice_hurt_event_failed",
                voice
            )
        end
    end
    local active_override = self:reject_hit_during_active_roll(
        receiver_address,
        key,
        now,
        cached,
        boundary
    )
    if active_override == false then
        return true
    end
    cached = self.decision_cache[key]
    if cached ~= nil then
        self:bump_boundary_metric(boundary, "duplicate_checks")
        if cached.decision == "REJECT" then
            self:bump_boundary_metric(boundary, "overrides")
            return true
        end
        self:bump_boundary_metric(boundary, "pass_through")
        return false
    end

    state.attempts = state.attempts + 1
    local attempt = state.attempts
    local sampled = Result.call(
        "dodge_random_sample",
        self.random,
        function(value)
            return type(value) == "number" and value >= 0 and value < 1,
                "random sample must be in [0, 1)"
        end
    )
    if not sampled.ok then
        state.last_reason = sampled.code
        self:cache_decision(key, "PASS", now, attempt)
        self:bump_boundary_metric(boundary, "pass_through")
        self.logger:result("ERROR", "dodge_random_sample_failed", sampled, {
            attempt = attempt,
            receiver_address = receiver_address,
            route = boundary.route,
        })
        return false
    end
    local decision = DodgePolicy.evaluate(sampled.value)
    state.last_reason = decision.reason
    -- 피격당 1회 도는 핫패스: INFO 배포에서 버려질 DEBUG 필드 테이블을
    -- 레벨 확인 전에 조립하지 않는다(1단계 최적화).
    if log_enabled(self.logger, "DEBUG") then
        self.logger:emit("DEBUG", "dodge_counter_decision", {
            attacker_address = source.address,
            attempt = attempt,
            causer_address = source.causer_address,
            chance = DodgePolicy.CHANCE,
            dodge = decision.dodge == true,
            original_return = boundary.original_return,
            random_sample = sampled.value,
            receiver_address = receiver_address,
            route = boundary.route,
            source_route = source.route,
            transport = boundary.transport,
        })
    end
    if decision.dodge ~= true then
        self:bump_boundary_metric(boundary, "pass_through")
        self:cache_decision(key, "PASS", now, attempt)
        return false
    end

    local start_context = {
        attempt = attempt,
        actor_generation = self.root.actor_generation,
        boundary = boundary,
        key = key,
        now = now,
        receiver = receiver,
        receiver_address = receiver_address,
        sample = sampled.value,
        source = source,
        runtime_generation = self.root.runtime_generation,
    }
    -- E1' 이후 미사일 살보와 회피는 소유권을 다투지 않는다. 살보 중에도
    -- 회피는 즉시 실행되고, 살보 쪽이 구르기 동안 발사만 미룬다.
    local started = self:dispatch_start_dodge(start_context)
    if not started.ok then
        -- 회피 무효화는 보호 기능 명세상 무조건이다. 구르기 연출이 사격
        -- 소유 양보·연출 쿨다운·검증 실패로 빠져도 피해 소거는 그대로
        -- 적용한다. 과거의 "피격 보존" 폴백은 명세 위반이자 0.6.10 살보
        -- 직후 생존성 저하의 원인이라 은퇴했다.
        state.damage_ignored = state.damage_ignored + 1
        state.nullified_without_roll = state.nullified_without_roll + 1
        state.last_reason = started.code
        self:cache_decision(key, "REJECT", now, attempt)
        self:bump_boundary_metric(boundary, "overrides")
        self.logger:emit("INFO", "dodge_nullified_without_roll", {
            attempt = attempt,
            cause = started.code,
            previous_action_class = started.meta
                and started.meta.previous_action_class or "none",
            previous_action_full_name = started.meta
                and started.meta.previous_action_full_name or "none",
            receiver_address = receiver_address,
            route = boundary.route,
        })
        return true
    end
    self:bump_boundary_metric(boundary, "overrides")
    return true
end

function DodgeCounter:native_damage_route_v2(defender_address)
    local state = self.root.dodge_counter
    local heli = self.root.helicopter_service
    local values = self.root.user_config and self.root.user_config.values or {}
    -- Scalar session identity only: never dereference a retired player here.
    if state.active == true and self.root.active == true
        and state.applicability_fallback_active ~= true
        and self.root.zoe and self.root.zoe.deployment_active == true
        and self.root.zoe.context_authorized ~= false
        and self.root.zoe.context_quarantined ~= true
        and heli and heli.active == true and heli.state == "MOUNTED"
        and heli.mounted_damage_mode == "native_bridge"
        and heli.mounted_session and heli.mounted_session.player_address
        and tostring(defender_address) == tostring(heli.mounted_session.player_address)
    then
        local reduction = tonumber(values.helicopter_player_damage_reduction) or 0
        if reduction > 0 then
            return 2000 + math.floor(100 * (1 - math.min(1, reduction)) + 0.5)
        end
        return NATIVE_DAMAGE_ROUTES.FOREIGN
    end
    local metrics_enabled = self.root.performance_metrics_enabled == true
    if metrics_enabled then
        state.native_bridge_route_callbacks =
            state.native_bridge_route_callbacks + 1
    end
    if state.active ~= true
        or state.applicability_fallback_active == true
        or self.root.active ~= true
        or self.root.zoe == nil
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
        or self.root.zoe.actor_address == nil
        or tostring(defender_address) ~= tostring(self.root.zoe.actor_address)
    then
        if metrics_enabled then
            state.native_bridge_route_foreign =
                state.native_bridge_route_foreign + 1
        end
        return NATIVE_DAMAGE_ROUTES.FOREIGN
    end

    local helicopter = self.root.helicopter_service
    if helicopter ~= nil
        and helicopter.active == true
        and helicopter.state == "MOUNTED"
        and helicopter.mounted_damage_mode == "native_bridge"
    then
        if metrics_enabled then
            state.native_bridge_route_mounted_zoe =
                state.native_bridge_route_mounted_zoe + 1
        end
        local helicopter_state = self.root.helicopter
        if type(helicopter_state) == "table" then
            helicopter_state.mounted_zoe_damage_observations =
                (helicopter_state.mounted_zoe_damage_observations or 0) + 1
            helicopter_state.reduced_damage_hits =
                (helicopter_state.reduced_damage_hits or 0) + 1
        end
        local reduction = tonumber(values.helicopter_zoe_damage_reduction) or 0.5
        if reduction == 0.5 then return NATIVE_DAMAGE_ROUTES.MOUNTED_ZOE end
        return 1000 + math.floor(100 * (1 - math.max(0, math.min(1, reduction))) + 0.5)
    end

    if metrics_enabled then
        state.native_bridge_route_zoe = state.native_bridge_route_zoe + 1
    end
    return NATIVE_DAMAGE_ROUTES.ZOE
end

function DodgeCounter:on_native_damage(
    receiver,
    attacker,
    attack_type,
    weapon_type,
    is_explosion,
    damage_info_address,
    popup_boundary
)
    local state = self.root.dodge_counter
    if state.active ~= true then
        return false
    end
    state.native_bridge_callbacks = state.native_bridge_callbacks + 1
    -- The process-wide native bridge outlives any one Zoe deployment.  A
    -- damage callback can therefore arrive after OnChangeOtomoActive retired
    -- the actor but before the native caller drops its wrapper.  Fence that
    -- case using Lua scalars before even asking UE4SS whether receiver is
    -- valid; IsValid itself can dereference a freed UObject pointer.
    if self.root.active ~= true
        or self.recall_retired == true
        or type(self.root.zoe) ~= "table"
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
        or self.root.zoe.actor_address == nil
    then
        state.native_bridge_filtered_callbacks =
            state.native_bridge_filtered_callbacks + 1
        state.last_reason = "ZOE_DEPLOYMENT_RETIRED"
        return false
    end
    if self.root.performance_metrics_enabled == true then
        state.native_bridge_full_lua_decisions =
            state.native_bridge_full_lua_decisions + 1
    end
    if state.applicability_fallback_active == true then
        state.native_bridge_filtered_callbacks =
            state.native_bridge_filtered_callbacks + 1
        state.last_reason = "APPLICABILITY_FALLBACK_OWNS_DAMAGE"
        return false
    end

    local direct_type = DIRECT_ATTACK_TYPES[tonumber(attack_type)]
    if direct_type == nil then
        state.native_bridge_filtered_callbacks =
            state.native_bridge_filtered_callbacks + 1
        state.last_reason = "NATIVE_NON_DIRECT_DAMAGE_PRESERVED"
        return false
    end
    state.native_bridge_direct_callbacks =
        state.native_bridge_direct_callbacks + 1

    if not self.ue:is_valid(receiver).ok then
        state.native_bridge_identity_failures =
            state.native_bridge_identity_failures + 1
        state.last_reason = "NATIVE_DAMAGE_OBJECT_INVALID"
        return false
    end
    local receiver_address = self.ue:address(receiver)
    if not receiver_address.ok
        or self.root.zoe == nil
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
        or self.root.zoe.actor_address == nil
        or tostring(receiver_address.value)
            ~= tostring(self.root.zoe.actor_address)
    then
        state.native_bridge_identity_failures =
            state.native_bridge_identity_failures + 1
        state.last_reason = "NATIVE_FOREIGN_DEFENDER"
        return false
    end
    if self.root.helicopter_service ~= nil
        and type(self.root.helicopter_service.is_session_active) == "function"
        and self.root.helicopter_service:is_session_active()
    then
        state.native_bridge_pass_through =
            state.native_bridge_pass_through + 1
        state.last_reason = "HELICOPTER_MOUNT_DAMAGE_PASSTHROUGH"
        return false
    end
    if not self.ue:is_valid(attacker).ok then
        state.native_bridge_identity_failures =
            state.native_bridge_identity_failures + 1
        state.last_reason = "NATIVE_ATTACKER_INVALID"
        return false
    end
    local attacker_address = self.ue:address(attacker)
    if not attacker_address.ok
        or tostring(receiver_address.value)
            == tostring(attacker_address.value)
    then
        state.native_bridge_identity_failures =
            state.native_bridge_identity_failures + 1
        state.last_reason = "NATIVE_ATTACKER_IDENTITY_INVALID"
        return false
    end
    receiver_address.value = tostring(receiver_address.value)
    attacker_address.value = tostring(attacker_address.value)
    state.native_bridge_exact_zoe = state.native_bridge_exact_zoe + 1
    if popup_boundary == true then
        state.damage_popup_detected = state.damage_popup_detected + 1
    end

    local source = self:resolve_attack_source(
        attacker,
        receiver_address.value
    )
    if not source.ok then
        state.native_bridge_source_failures =
            state.native_bridge_source_failures + 1
        state.last_reason = source.code
        self.logger:result("WARN", "dodge_native_attack_source_failed", source, {
            attack_type = direct_type,
            attacker_address = attacker_address.value,
            receiver_address = receiver_address.value,
        })
        return false
    end

    self:mark_native_boundary_proven(receiver_address.value)
    local boundary = {
        attack_type = direct_type,
        explosion = is_explosion == true,
        kind = "NATIVE",
        original_return = "ORIGINAL_CALL_AVAILABLE",
        rejection_mode = popup_boundary == true
            and "SKIP_POPUP_REGISTRATION_AND_DAMAGE_PIPELINE"
            or "SKIP_ORIGINAL_BEFORE_DAMAGE_PIPELINE",
        route = popup_boundary == true
            and NATIVE_POPUP_ROUTE or NATIVE_DAMAGE_ROUTE,
        transport = popup_boundary == true
            and NATIVE_POPUP_TRANSPORT or NATIVE_DAMAGE_TRANSPORT,
        weapon_type = tonumber(weapon_type),
        damage_info_address = tostring(damage_info_address or "none"),
    }
    local reject = self:handle_direct_hit(
        receiver,
        receiver_address.value,
        source.value,
        nil,
        boundary
    )
    -- Per-hit native bridge traffic is intentionally counter-only.  The
    -- selected dodge already emits one lifecycle event, while multi-hit
    -- attacks can call this boundary many times inside the same roll window.
    return reject == true
end

function DodgeCounter:on_applicability_result(
    _,
    return_param,
    causer_param,
    receiver_param,
    component_param
)
    local state = self.root.dodge_counter
    if state.active ~= true then
        return nil
    end
    state.applicability_callbacks = state.applicability_callbacks + 1
    -- This post-hook can be delivered for a damage operation that overlapped
    -- recall.  Do not unwrap its return/receiver/component parameters once the
    -- scalar deployment fence says Zoe has been retired.
    if self.root.active ~= true
        or self.recall_retired == true
        or type(self.root.zoe) ~= "table"
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
        or self.root.zoe.actor_address == nil
    then
        state.applicability_pass_through =
            state.applicability_pass_through + 1
        state.last_reason = "ZOE_DEPLOYMENT_RETIRED"
        return nil
    end
    local original = unwrap_boolean(
        self.ue,
        return_param,
        "dodge_applicability_original_return"
    )
    if not original.ok then
        state.applicability_unwrap_failures =
            state.applicability_unwrap_failures + 1
        state.last_reason = original.code
        self:observe_applicability("ORIGINAL_RETURN_UNWRAP_FAILED", {
            reason = original.code,
        })
        return nil
    end
    if original.value ~= true then
        state.applicability_original_false =
            state.applicability_original_false + 1
        state.last_reason = "ORIGINAL_NOT_APPLICABLE"
        return nil
    end
    state.applicability_original_true =
        state.applicability_original_true + 1

    local receiver = unwrap_hook_uobject(
        self.ue,
        receiver_param,
        "dodge_applicability_receiver"
    )
    if not receiver.ok then
        state.applicability_unwrap_failures =
            state.applicability_unwrap_failures + 1
        state.last_reason = receiver.code
        self:observe_applicability("RECEIVER_UNWRAP_FAILED", {
            reason = receiver.code,
        })
        return nil
    end
    local receiver_address = self:stable_address(
        receiver.value,
        "dodge_applicability_receiver_address"
    )
    if not receiver_address.ok
        or self.root.zoe == nil
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.actor_address == nil
        or receiver_address.value ~= tostring(self.root.zoe.actor_address)
    then
        state.defender_mismatches = state.defender_mismatches + 1
        state.applicability_identity_failures =
            state.applicability_identity_failures + 1
        state.last_reason = "FOREIGN_DEFENDER"
        if self.root.zoe ~= nil
            and self.root.zoe.deployment_active == true
        then
            local description = self.ue:describe_object(receiver.value)
            self:observe_applicability("FOREIGN_DEFENDER", {
                receiver_address = receiver_address.ok
                    and receiver_address.value or "unavailable",
                receiver_class = description.class,
                receiver_full_name = description.full_name,
                zoe_address = self.root.zoe.actor_address or "none",
            }, 3)
        end
        return nil
    end
    state.applicability_exact_zoe = state.applicability_exact_zoe + 1
    local receiver_description = self.ue:describe_object(receiver.value)
    self:observe_applicability("EXACT_ZOE_ORIGINAL_TRUE", {
        original_return = true,
        receiver_address = receiver_address.value,
        receiver_class = receiver_description.class,
        receiver_full_name = receiver_description.full_name,
    })

    -- The native bridge runs before this utility call and owns the one random
    -- decision for its damage_info address. If it preserved the hit, sampling
    -- again here would turn a 20% dodge into two independent chances. Keep the
    -- applicability hook only as a fail-closed fallback when the native bridge
    -- has not observed any damage callback in this runtime.
    if state.native_bridge_callbacks > 0 then
        state.applicability_pass_through =
            state.applicability_pass_through + 1
        state.last_reason = "NATIVE_DAMAGE_DECISION_ALREADY_OWNED"
        self:observe_applicability("NATIVE_DECISION_PRESERVED", {
            native_bridge_callbacks = state.native_bridge_callbacks,
            random_resampled = false,
            receiver_address = receiver_address.value,
        })
        return nil
    end

    local causer = unwrap_hook_uobject(
        self.ue,
        causer_param,
        "dodge_applicability_causer"
    )
    if not causer.ok then
        state.applicability_source_failures =
            state.applicability_source_failures + 1
        state.last_reason = "DIRECT_ATTACK_CAUSER_UNAVAILABLE"
        self:observe_applicability("CAUSER_UNWRAP_FAILED", {
            receiver_address = receiver_address.value,
            reason = causer.code,
        })
        return nil
    end
    local source = self:resolve_attack_source(
        causer.value,
        receiver_address.value
    )
    if not source.ok then
        state.applicability_source_failures =
            state.applicability_source_failures + 1
        state.last_reason = source.code
        local causer_description = self.ue:describe_object(causer.value)
        self:observe_applicability("DIRECT_ATTACK_SOURCE_FAILED", {
            causer_address = self:stable_address(
                causer.value,
                "dodge_applicability_observation_causer"
            ).value or "unavailable",
            causer_class = causer_description.class,
            causer_full_name = causer_description.full_name,
            reason = source.code,
            receiver_address = receiver_address.value,
        })
        return nil
    end
    self:observe_applicability("DIRECT_ATTACK_SOURCE_RESOLVED", {
        attacker_address = source.value.address,
        causer_address = source.value.causer_address,
        receiver_address = receiver_address.value,
        source_route = source.value.route,
    })
    self:mark_boundary_proven(receiver_address.value)
    local component = optional_hook_uobject(
        self.ue,
        component_param,
        "dodge_applicability_received_component"
    )
    local component_value = component.ok and component.value or nil
    local reject = self:handle_direct_hit(
        receiver.value,
        receiver_address.value,
        source.value,
        component_value,
        {
            kind = "APPLICABILITY",
            original_return = true,
            rejection_mode = "RETURN_FALSE",
            route = APPLICABILITY_HOOK.route,
            transport = "APPLICABLE_DAMAGE_BOOL",
        }
    )
    if reject == true then
        return false
    end
    return nil
end

-- Recall is a destruction boundary, not a normal dodge terminal.  By the
-- lifecycle after-listener, actor/action/component/projectile wrappers may be
-- dangling even if a Lua IsValid call appears catchable.  Advance/cancel by
-- scalar ownership and abandon every owner-attached reference without calling
-- CancelAction, collision restoration, IsValid or any projectile method.
function DodgeCounter:on_zoe_recalled(event)
    local reason = type(event) == "table" and event.reason or nil
    local deployment_serial = type(event) == "table"
        and (tonumber(event.deployment_serial)
            or tonumber(event.lifecycle_serial))
        or nil
    self.deployment_serial = deployment_serial
        or tonumber(self.root.deployment_serial)
    if self.recall_retired == true
        and (self.deployment_serial == nil
            or self.deployment_serial == self.last_recall_serial)
    then
        return Result.ok(
            false,
            "dodge_counter_recall_already_retired",
            "dodge_counter_recall"
        )
    end
    self.recall_retired = true
    self.last_recall_serial = self.deployment_serial

    local record = self.record
    local record_was_active = record ~= nil
    -- Retire raw references first so even a re-entrant native bridge observes
    -- the service as dormant before registry cancellation begins.
    self:capture_bullet_collision_dirty_lease(
        reason or "zoe_recalled"
    )
    self.record = nil
    self.pending_start_context = nil
    self.last_start_result = nil
    self.pending_grenade_keys = {}
    self.grenade_flights = {}
    self.grenade_blueprint_events = {}
    self.decision_cache = {}

    -- Deployment advance already detached every stale actor-token user
    -- callback without entering UE4SS.  Native cancellation inside the
    -- lifecycle pre-hook would re-enter delayed-action bookkeeping at the
    -- exact destruction boundary this path is intended to keep minimal.

    local state = self.root.dodge_counter
    state.action_id = nil
    state.owner = nil
    state.owner_count = 0
    state.state = DodgeCounter.STATES.DORMANT
    state.last_grenade_address = nil
    if record_was_active then
        state.last_terminal = "CANCELLED"
        state.last_reason = reason or "zoe_recalled"
    end
    return Result.ok(
        record_was_active,
        "dodge_counter_recalled",
        "dodge_counter_recall"
    )
end

function DodgeCounter:on_context_quarantined(event)
    local reason = type(event) == "table" and event.reason
        or "party_probe_unknown"
    local record_was_active = self.record ~= nil
    self:capture_bullet_collision_dirty_lease(reason)
    self.record = nil
    self.pending_start_context = nil
    self.last_start_result = nil
    self.pending_grenade_keys = {}
    self.grenade_flights = {}
    self.grenade_blueprint_events = {}
    self.decision_cache = {}
    local state = self.root.dodge_counter
    state.action_id = nil
    state.owner = nil
    state.owner_count = 0
    state.state = DodgeCounter.STATES.DORMANT
    state.last_grenade_address = nil
    if record_was_active then
        state.last_terminal = "CANCELLED"
        state.last_reason = reason
    end
    return Result.ok(record_was_active, "dodge_context_quarantined",
        "dodge_context_quarantine")
end

-- Scalar-only lifecycle pre-listener.  The recall event intentionally needs
-- no actor context because the pre-hook owns raw-reference retirement.
function DodgeCounter:on_zoe_lifecycle_changing(event)
    if type(event) ~= "table" or event.is_zoe ~= true
        or type(event.active) ~= "boolean"
    then
        return Result.ok(
            false,
            "dodge_counter_lifecycle_change_ignored",
            "dodge_counter_lifecycle_change"
        )
    end
    self.deployment_serial = tonumber(event.deployment_serial)
        or tonumber(event.lifecycle_serial)
        or tonumber(self.root.deployment_serial)
    if event.active == true then
        self.recall_retired = false
        return Result.ok(
            false,
            "dodge_counter_deployment_advanced",
            "dodge_counter_lifecycle_change"
        )
    end
    return self:on_zoe_recalled(event)
end

function DodgeCounter:clear(reason, options)
    local operation = reason or "dodge_clear"
    local discard_uobjects = type(options) == "table"
        and options.discard_uobjects == true
    local record_was_active = self.record ~= nil
    local pending_grenade_action_keys = {}
    local grenade_observation_action_ids = {}

    if discard_uobjects then
        for key in pairs(self.pending_grenade_keys or {}) do
            pending_grenade_action_keys[#pending_grenade_action_keys + 1] = key
        end
        local seen_action_ids = {}
        for _, flight in pairs(self.grenade_flights or {}) do
            local action_id = type(flight) == "table"
                and rawget(flight, "action_id") or nil
            if action_id ~= nil and seen_action_ids[tostring(action_id)] ~= true
            then
                seen_action_ids[tostring(action_id)] = true
                grenade_observation_action_ids[
                    #grenade_observation_action_ids + 1
                ] = tostring(action_id)
            end
        end
    end

    -- Map/reset/teardown callers cross a world-lifetime boundary.  Cached
    -- wrappers may already dangle there, so retire them before even cancelling
    -- registry entries; the ordinary one-argument clear keeps the live-actor
    -- restoration contract used by action terminals and helicopter quiesce.
    if discard_uobjects then
        self.bullet_collision_snapshot = nil
        self.bullet_collision_dirty_lease = nil
        self.record = nil
        self.pending_start_context = nil
        self.last_start_result = nil
        self.pending_grenade_keys = {}
        self.grenade_flights = {}
        self.grenade_blueprint_events = {}
        self.decision_cache = {}
        self.bullet_class = nil
        self.bullet_creator = nil
        self.grenade_explosion_class = nil
        self.grenade_material = nil
        self.grenade_mesh = nil
        self.grenade_weapon = nil
        self.gameplay_statics = nil
        self.primitive_component_class = nil
        self.deployment_serial = tonumber(self.root.deployment_serial)
        self.last_recall_serial = self.deployment_serial
        self.recall_retired = true

        local state = self.root.dodge_counter
        state.action_id = nil
        state.owner = nil
        state.owner_count = 0
        state.state = DodgeCounter.STATES.DORMANT
        state.last_grenade_address = nil
        if record_was_active then
            state.last_terminal = "CANCELLED"
            state.last_reason = operation
        end
    end

    local results = {}
    results[#results + 1] = self.actions:cancel(
        NATIVE_BRIDGE_FALLBACK_KEY,
        operation
    )
    results[#results + 1] = self:remove_native_bridge_callback()
    if discard_uobjects then
        results[#results + 1] = self.actions:cancel(
            DODGE_WINDOW_KEY,
            operation
        )
        for _, key in ipairs(pending_grenade_action_keys) do
            results[#results + 1] = self.actions:cancel(key, operation)
        end
        for _, action_id in ipairs(grenade_observation_action_ids) do
            results[#results + 1] = self.actions:cancel(
                GRENADE_DETONATION_KEY_PREFIX .. action_id,
                operation
            )
            results[#results + 1] = self.actions:cancel(
                GRENADE_SAFETY_KEY_PREFIX .. action_id,
                operation
            )
            if self.grenade_diagnostics ~= nil then
                results[#results + 1] = self.grenade_diagnostics:cancel_actions(
                    self,
                    action_id,
                    operation
                )
            end
        end
    else
        results[#results + 1] = self:restore_owned_bullet_collision(
            operation
        )
        self.bullet_collision_dirty_lease = nil
        results[#results + 1] = self:cancel_grenade_observations(
            operation
        )
        if self.record ~= nil then
            results[#results + 1] = self:cancel_roll(
                self.record,
                operation
            )
            results[#results + 1] = self:finish(
                "CANCELLED",
                operation
            )
        else
            results[#results + 1] = self.actions:cancel(
                DODGE_WINDOW_KEY,
                operation
            )
            results[#results + 1] = self:cancel_pending_grenades(
                operation
            )
        end
    end
    self.bullet_class = nil
    self.bullet_creator = nil
    self.core_asset_failure = nil
    self.decision_cache = {}
    self.pending_start_context = nil
    self.last_start_result = nil
    self.pending_grenade_keys = {}
    if self.grenade_diagnostics ~= nil then
        results[#results + 1] = self.grenade_diagnostics:clear(
            self,
            operation
        )
    end
    self.grenade_begin_play_hook_active = false
    self.grenade_explosion_class = nil
    self.grenade_fuse_hook_active = false
    self.grenade_weapon = nil
    self.gameplay_statics = nil
    self.primitive_component_class = nil
    self.root.dodge_counter.active = false
    self.root.dodge_counter.core_asset_blocked = false
    self.root.dodge_counter.native_bridge_ready = false
    self.root.dodge_counter.damage_popup_hook_active = false
    self.root.dodge_counter.applicability_fallback_active = false
    results[#results + 1] = self.hooks:unregister(
        APPLICABILITY_HOOK.key,
        operation
    )
    return Result.combine("dodge_counter_clear", results)
end

DodgeCounter.GRENADE_WEAPON_CLASS = GRENADE_WEAPON_CLASS
DodgeCounter.GRENADE_PROJECTILE_CLASS = GRENADE_PROJECTILE_CLASS
DodgeCounter.GRENADE_EXPLOSION_CLASS = GRENADE_EXPLOSION_CLASS
DodgeCounter.BULLET_CREATOR_CLASS = BULLET_CREATOR_CLASS
DodgeCounter.HOOK_PATH = APPLICABILITY_HOOK.path
DodgeCounter.NATIVE_BRIDGE_CALLBACK = NATIVE_DECISION_CALLBACK
DodgeCounter.NATIVE_ROUTE_CALLBACK = NATIVE_ROUTE_CALLBACK
DodgeCounter.NATIVE_BRIDGE_READY_CALLBACK = NATIVE_BRIDGE_READY_CALLBACK
DodgeCounter.NATIVE_POPUP_EVENT_CALLBACK = NATIVE_POPUP_EVENT_CALLBACK
DodgeCounter.NATIVE_BRIDGE_READY_LATCH = NATIVE_BRIDGE_READY_LATCH
DodgeCounter.NATIVE_BRIDGE_FALLBACK_KEY = NATIVE_BRIDGE_FALLBACK_KEY
DodgeCounter.NATIVE_BRIDGE_FALLBACK_MS = NATIVE_BRIDGE_FALLBACK_MS
DodgeCounter.NATIVE_DAMAGE_ROUTE = NATIVE_DAMAGE_ROUTE
DodgeCounter.NATIVE_POPUP_ROUTE = NATIVE_POPUP_ROUTE
DodgeCounter.DODGE_ACTION_LEFT = DODGE_ACTION_LEFT
DodgeCounter.DODGE_ACTION_RIGHT = DODGE_ACTION_RIGHT
DodgeCounter.DODGE_WINDOW_MS = DODGE_WINDOW_MS
DodgeCounter.DECISION_CACHE_SECONDS = DECISION_CACHE_SECONDS
DodgeCounter.TUNING = TUNING
DodgeCounter.GRENADE_FUSE_MS = GRENADE_FUSE_MS

return DodgeCounter
