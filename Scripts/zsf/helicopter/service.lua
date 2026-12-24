-- The helicopter service: its fields and hooks, its start and end. The parts live in their own files.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local CONFIG = Constants.CONFIG
local PARTNER_PREPARE_KEY = Constants.PARTNER_PREPARE_KEY
local PLAYER_VISUAL_RESTORE_KEY = Constants.PLAYER_VISUAL_RESTORE_KEY
local STATES, TICK_KEY = Constants.STATES, Constants.TICK_KEY
local ZOE_VISUAL_RESTORE_KEY = Constants.ZOE_VISUAL_RESTORE_KEY

local HelicopterService = {}
HelicopterService.__index = HelicopterService
HelicopterService.STATES = STATES

local PARTS = {
    fields = require("zsf.helicopter.fields"),
    objects = require("zsf.helicopter.objects"),
    component_tick = require("zsf.helicopter.component_tick"),
    partner_component = require("zsf.helicopter.partner_component"),
    ride_link = require("zsf.helicopter.ride_link"),
    session = require("zsf.helicopter.session"),
    flight = require("zsf.helicopter.flight"),
    partner_ui = require("zsf.helicopter.partner_ui"),
    sounds = require("zsf.helicopter.sounds"),
    proxy = require("zsf.helicopter.proxy"),
    view = require("zsf.helicopter.view"),
    boarding = require("zsf.helicopter.boarding"),
    input = require("zsf.helicopter.input"),
    visuals = require("zsf.helicopter.visuals"),
    shooters = require("zsf.helicopter.shooters"),
    landing = require("zsf.helicopter.landing"),
    ride_state = require("zsf.helicopter.ride_state"),
    reactions = require("zsf.helicopter.reactions"),
    diagnostics = require("zsf.helicopter.diagnostics"),
    partner_requests = require("zsf.helicopter.partner_requests"),
    interact = require("zsf.helicopter.interact"),
    passengers = require("zsf.helicopter.passengers"),
    recall = require("zsf.helicopter.recall"),
    lifecycle = require("zsf.helicopter.lifecycle"),
    machinegun = require("zsf.helicopter.machinegun"),
    map_heading = require("zsf.helicopter.map_heading"),
    rockets = require("zsf.helicopter.rockets"),
    combat_context = require("zsf.helicopter.combat_context"),
    user_options = require("zsf.helicopter.user_options"),
    dismount = require("zsf.helicopter.dismount"),
    teleport_guard = require("zsf.helicopter.teleport_guard"),
    gunfire = require("zsf.helicopter.gunfire"),
    tick = require("zsf.helicopter.tick"),
}
for part, methods in pairs(PARTS) do
    for name, method in pairs(methods) do
        assert(HelicopterService[name] == nil,
            "helicopter method defined twice: " .. part .. ":" .. name)
        HelicopterService[name] = method
    end
end

local PLAYER_INTERACTION_HOOK = {
    key = "zsf_helicopter_player_interaction",
    path = "/Script/Pal.PalInteractComponent:StartTriggerInteract",
}
local PARTNER_RESTRICTION_HOOK = {
    key = "zsf_helicopter_partner_restriction",
    path = "/Script/Pal.PalPartnerSkillParameterComponent:IsRestrictedByItems",
}
local PLAYER_CONTROLLER_PACKAGE =
    "/Game/Pal/Blueprint/Controller/BP_PalPlayerController"
local PARTNER_COOP_REQUEST_HOOK = {
    key = "zsf_helicopter_partner_coop_request",
    path = PLAYER_CONTROLLER_PACKAGE
        .. ".BP_PalPlayerController_C:OnStartCoopRequest",
}
local PARTNER_SKILL_NAME_HOOK = {
    key = "zsf_helicopter_partner_skill_name",
    path = "/Script/Pal.PalUIUtility:GetPartnerSkillName",
}
local PARTNER_SKILL_DESCRIPTION_HOOK = {
    key = "zsf_helicopter_partner_skill_description",
    path = "/Script/Pal.PalUIUtility:GetPalFirstActivatedInfo",
}
local PARTNER_FORMATTED_DESCRIPTION_HOOK = {
    key = "zsf_helicopter_partner_formatted_description",
    path = "/Script/Pal.PalUIUtility:GetFormatedFirstActivatedInfoText",
}
local PARTNER_FIXED_RANK_DESCRIPTION_HOOK = {
    key = "zsf_helicopter_partner_fixed_rank_description",
    path = "/Script/Pal.PalUIUtility:GetFormatedFirstActivatedInfoTextFixedRank",
}

function HelicopterService.new(root, ue, logger, hooks, actions, options)
    local settings = options or {}
    local service = setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        hooks = hooks,
        actions = actions,
        active = false,
        state = STATES.ABSENT,
        hooks_installed = false,
        partner_coop_request_hook_installed = false,
        partner_coop_request_hook_attempt_address = nil,
        partner_coop_request_hook_retry_at = 0.0,
        mounted_damage_reaction_hook_installed = false,
        helicopter_session_serial = 0,
        map_session_references_retired = false,
        map_session_retirement_epoch = nil,
        tick_serial = 0,
        tick_driver = "unstarted",
        map_icon_probe_counts = {},
        partner_restriction_override_failure_logged = false,
        partner_ui_name_override_logged = false,
        partner_ui_name_failure_logged = false,
        partner_ui_description_override_logged = false,
        partner_ui_description_failure_logged = false,
        random = settings.random or math.random,
    }, HelicopterService)
    service:empty_world_fields()
    root.helicopter = {
        active = false,
        state = STATES.ABSENT,
        partner_skill_ready = false,
        summon_attempts = 0,
        summon_successes = 0,
        clearance_rejections = 0,
        blocked_rejections = 0,
        mount_count = 0,
        dismount_count = 0,
        condensation_level = 0,
        mounted_flight_speed = CONFIG.flight_speed,
        mounted_sprint_speed = CONFIG.flight_sprint_speed,
        boarding_weapon_waits = 0,
        propeller_starts = 0,
        propeller_stops = 0,
        propeller_failures = 0,
        rockets_fired = 0,
        boarding_voice_requests = 0,
        boarding_voice_deferred_missing_asset = 0,
        mounted_interact_dispatches = 0,
        mounted_interact_native_cycles = 0,
        mounted_interact_dispatch_failures = 0,
        mounted_interact_flag_clears = 0,
        mounted_damage_reaction_hook_events = 0,
        mounted_damage_reaction_hook_suppressions = 0,
        mounted_damage_reaction_hook_failures = 0,
        tick_driver = "unstarted",
        tick_driver_fallbacks = 0,
        tick_count = 0,
        tick_halt_count = 0,
        tick_loop_registrations = 0,
        tick_wake_count = 0,
    }
    return service
end

function HelicopterService:ensure_partner_coop_request_hook()
    if self.partner_coop_request_hook_installed == true then
        return Result.ok(
            false,
            "partner_coop_request_hook_current",
            "helicopter_hooks"
        )
    end
    if not self.active or not self:is_valid(self.player_controller) then
        return Result.ok(
            false,
            "partner_coop_request_controller_unavailable",
            "helicopter_hooks"
        )
    end

    local controller_address = self:address(self.player_controller)
    local now = self:clock_now()
    if controller_address == nil then
        return Result.ok(
            false,
            "partner_coop_request_controller_unaddressable",
            "helicopter_hooks"
        )
    end
    if self.partner_coop_request_hook_attempt_address == controller_address
        and now < (self.partner_coop_request_hook_retry_at or 0.0)
    then
        return Result.ok(
            false,
            "partner_coop_request_hook_retry_wait",
            "helicopter_hooks"
        )
    end

    self.partner_coop_request_hook_attempt_address = controller_address
    self.partner_coop_request_hook_retry_at = now + 3.0
    local registered = self.hooks:register_hook(
        PARTNER_COOP_REQUEST_HOOK.key,
        PARTNER_COOP_REQUEST_HOOK.path,
        function(...)
            return self:on_native_partner_coop_requested(...)
        end,
        nil
    )
    local accepted = registered.ok == true
        or registered.code == "duplicate_registration"
    self.partner_coop_request_hook_installed = accepted
    if accepted then
        self.logger:emit("INFO", "helicopter_partner_request_hook_ready", {
            controller_address = controller_address,
            path = PARTNER_COOP_REQUEST_HOOK.path,
        })
    else
        self.logger:result(
            "WARN",
            "helicopter_partner_request_hook_unavailable",
            registered,
            {
                controller_address = controller_address,
                gameplay_continues = true,
            }
        )
    end
    return registered
end

function HelicopterService:install_hooks()
    if self.hooks_installed then
        return Result.ok(false, "hooks_already_installed", "helicopter_hooks")
    end
    local results = {
        self.hooks:register_hook(
            PLAYER_INTERACTION_HOOK.key,
            PLAYER_INTERACTION_HOOK.path,
            function(context)
                return self:on_player_interaction_started(context)
            end,
            nil
        ),
        self.hooks:register_hook(
            PARTNER_RESTRICTION_HOOK.key,
            PARTNER_RESTRICTION_HOOK.path,
            nil,
            function(...)
                return self:on_partner_restriction_query(...)
            end
        ),
        self.hooks:register_hook(
            PARTNER_SKILL_NAME_HOOK.key,
            PARTNER_SKILL_NAME_HOOK.path,
            nil,
            function(...)
                return self:on_partner_skill_name(...)
            end
        ),
        self.hooks:register_hook(
            PARTNER_SKILL_DESCRIPTION_HOOK.key,
            PARTNER_SKILL_DESCRIPTION_HOOK.path,
            nil,
            function(...)
                return self:on_partner_skill_description(...)
            end
        ),
        self.hooks:register_hook(
            PARTNER_FORMATTED_DESCRIPTION_HOOK.key,
            PARTNER_FORMATTED_DESCRIPTION_HOOK.path,
            nil,
            function(...) return self:on_partner_formatted_description(...) end
        ),
        self.hooks:register_hook(
            PARTNER_FIXED_RANK_DESCRIPTION_HOOK.key,
            PARTNER_FIXED_RANK_DESCRIPTION_HOOK.path,
            nil,
            function(...) return self:on_partner_fixed_rank_description(...) end
        ),
    }
    -- 탑승 피격 반응 훅(OnDamageReaction)은 지상 전투에서도 피격마다
    -- 발화하는 최다 빈도 UE4SS 훅이라, 상류 훅 디스패처 경합
    -- (UE4SS-RE#1372: 핫 함수 훅 + 초기화 중 오브젝트 = pcall 이 못 잡는
    -- 네이티브 AV)을 피해 헬기 세션 동안에만 설치한다.
    -- set_bp_state 의 ABSENT 전이가 수명을 소유한다.
    -- 지도 아이콘 방향 정렬 훅. 위젯 BP 동기 load_asset 이 서비스 시작
    -- (맵 진입 버스트) 틱에 얹히지 않게 월드 안정 후 지연 단발로 로드와
    -- 등록을 함께 마친다 - 첫 탑승 전에 훅까지 준비되므로 지도 화살표
    -- 연출은 동일하다. 실패해도 게임플레이에는 영향이 없고 다음 탑승
    -- 확정(map_icon_hook_installed ~= true 재시도)이 보험으로 남는다.
    local map_icon_deferred = false
    if self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
        and type(self.root.make_token) == "function"
        and type(self.root.next_action_id) == "function"
    then
        local token = self.root:make_token(self.root:next_action_id())
        local scheduled = self.root.actions:schedule(
            "zsf_helicopter_map_icon_warmup",
            3000,
            token,
            function()
                self:ensure_map_icon_hook()
                return Result.ok(
                    true,
                    "map_icon_hook_warmup",
                    "helicopter_hooks"
                )
            end
        )
        map_icon_deferred = scheduled.ok == true
    end
    if not map_icon_deferred then
        self:ensure_map_icon_hook()
    end
    local combined = Result.combine("helicopter_hooks", results)
    self.hooks_installed = combined.ok == true
    return combined
end

function HelicopterService:start()
    if self.active then
        return Result.ok(false, "already_started", "helicopter_start")
    end
    -- LoadMapPost reuses this service object. A retirement latch authorizes
    -- idempotence only inside its old LoadMapPre epoch and must never make a
    -- normal teardown in the new world look complete.
    self.map_session_references_retired = false
    self.map_session_retirement_epoch = nil
    self.passenger_restore_eligible_tick = nil
    self.active = true
    -- Runtime acquisition refuses to publish a replacement root unless the
    -- previous service teardown succeeds. Do not scan the global object array
    -- here: it can still contain an old pending-kill proxy whose Lua wrapper
    -- must never be dereferenced after K2_DestroyActor.
    local hooks = self:install_hooks()
    -- One stable game-thread loop owns flight, cleanup and the guarded human
    -- partner hold while Zoe is deployed or a helicopter session has work.
    -- Lifecycle dispatch wakes it; an absent, recalled Zoe leaves no 10 Hz loop.
    local scheduled = self:schedule_tick_driver()
    return Result.combine(
        "helicopter_start",
        { hooks, scheduled }
    )
end

-- Ends the service. It reports an error and stays alive while a get-off or the removal of the
-- helicopter still needs another tick; the caller tries again.
function HelicopterService:clear(reason)
    reason = reason or "helicopter_clear"
    -- LoadMapPre must sever every old-world UObject edge before any ordinary
    -- clear callback (notably landing-assist AI restoration) can run. The
    -- helper is authorized only by the exact synchronous retirement epoch.
    local world_left = self:retire_map_loading_session_references(reason)
    self:release_mounted_sp_lease(self.mounted_session)
    if not world_left
        and (self:is_native_getoff_retry_fenced()
            or self:force_teardown(reason) ~= true)
    then
        return Result.err(
            "helicopter_dismount_confirmation_pending",
            "GetOff confirmation still owns the active service tick",
            "helicopter_clear",
            {}
        )
    end
    if self.proxy_cleanup_actor ~= nil then
        return Result.err(
            "helicopter_proxy_cleanup_unconfirmed",
            "the helicopter is not removed yet",
            "helicopter_clear",
            {}
        )
    end

    self.active = false
    for _, key in ipairs({
        TICK_KEY,
        PARTNER_PREPARE_KEY,
        PLAYER_VISUAL_RESTORE_KEY,
        ZOE_VISUAL_RESTORE_KEY,
        "zsf_map_icon_local_restore",
    }) do
        self.actions:cancel(key, reason)
    end
    self:set_tick_driver("stopped")
    if world_left then
        -- Preserve the teardown metric/idempotence path without touching an
        -- old-world UObject: force_teardown immediately re-enters the exact
        -- scalar retirement helper and returns.
        self:force_teardown(reason)
    end

    -- What the ride leaves behind for a while is put back at once.
    self:start_landing_ai()
    self:restore_expected_character_visual(self.player_visual_restore_snapshot)
    self:restore_expected_character_visual(self.zoe_visual_restore_snapshot)
    self:destroy_session_partner_component()
    self:put_zoe_away()

    self:retire_all_callbacks()
    self:empty_world_fields()
    self:empty_published_fields(reason)
    return Result.ok(true, "helicopter_cleared", "helicopter_clear")
end

return HelicopterService
