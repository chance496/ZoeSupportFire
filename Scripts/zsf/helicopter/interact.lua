-- The interact key and the interaction sphere around the player.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local INTERACT_COMPONENT_CLASS = Constants.INTERACT_COMPONENT_CLASS
local SPHERE_COMPONENT_CLASS = Constants.SPHERE_COMPONENT_CLASS
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local Interact = {}

-- EPalInteractiveObjectActionType::Interact1. This is the reflected enum ABI,
-- not a keyboard key code.
local PRIMARY_INTERACT_ACTION_TYPE = 1

local RIDER_COMPONENT_CLASS =
    "/Script/Pal.PalRiderComponent"

function Interact:update_mounted_interact_adapter(now)
    local down, held_seconds = self:primary_interact_input_state(now)
    local cycle = self.mounted_interact_cycle
    if down then
        if cycle == nil then
            cycle = {
                pressed_at = now,
                native_seen = self.partner_interaction_latched == true
                    or self.mounted_native_interact_seen == true,
                held_seconds = held_seconds,
            }
            self.mounted_interact_cycle = cycle
            self.mounted_native_interact_seen = false
            -- A tap is the moment the player expects interaction to work, so
            -- a re-disabled entry flag is re-cleared before the release edge.
            self:clear_mounted_interact_disable_flags("mounted_tap")
        end
        if self.partner_interaction_latched == true
            or self.mounted_native_interact_seen == true
        then
            cycle.native_seen = true
        end
        if held_seconds > cycle.held_seconds then
            cycle.held_seconds = held_seconds
        end
        return false
    end
    -- 릴리스 에지: 마지막 표본과 릴리스 사이에 도착한 네이티브 전달을
    -- 사이클에 접은 뒤에 상태를 지운다 - 안 접으면 스톡 전달이 살아나는
    -- 날 이중 디스패치가 된다.
    if self.mounted_native_interact_seen == true and cycle ~= nil then
        cycle.native_seen = true
    end
    self.mounted_interact_cycle = nil
    self.mounted_native_interact_seen = false
    if cycle == nil then
        return false
    end
    if cycle.native_seen then
        self.root.helicopter.mounted_interact_native_cycles =
            self.root.helicopter.mounted_interact_native_cycles + 1
        return false
    end
    if cycle.held_seconds >= CONFIG.partner_hold_seconds then
        return false
    end
    return self:dispatch_mounted_interact(cycle)
end

function Interact:dispatch_mounted_interact(cycle)
    local helicopter = self.root.helicopter
    -- 디스패치 표적: 후보를 실제로 쥔 컴포넌트가 우선이다. 바닐라
    -- 탑승 의미론상 후보는 탈것(조이) 쪽 컴포넌트로 모이고, 플레이어
    -- 쪽은 폴백이다.
    local component = nil
    local dispatch_target = "none"
    local zoe_component = self.zoe_interact_component
    if self:is_valid(zoe_component) then
        local zoe_probe = self:mounted_interact_probe(zoe_component)
        if type(zoe_probe.candidates) == "number"
            and zoe_probe.candidates > 0
        then
            component = zoe_component
            dispatch_target = "ride_actor"
        end
    end
    if component == nil and self:is_valid(self.player_interact_component) then
        component = self.player_interact_component
        dispatch_target = "player"
    end
    if component == nil and self:is_valid(zoe_component) then
        component = zoe_component
        dispatch_target = "ride_actor_fallback"
    end
    self.last_mounted_interact_dispatch_target = dispatch_target
    if not self:is_valid(component) then
        helicopter.mounted_interact_dispatch_failures =
            helicopter.mounted_interact_dispatch_failures + 1
        self.logger:emit(
            "WARN",
            "helicopter_mounted_interact_component_missing",
            { gameplay_continues = true }
        )
        return false
    end
    -- Never stack a replayed trigger onto an interaction that is already in
    -- progress (an open statue menu keeps IsInteracting true, and raw
    -- IsInputKeyDown still samples F while UI input mode owns the key).
    local busy_checks =
        { "IsInteracting", "IsOnePushInteracting", "IsToggleInteracting" }
    for _, method_name in ipairs(busy_checks) do
        local ok, value = reflected_call(component, method_name)
        if ok and unwrap(value) == true then
            return false
        end
    end
    self.mounted_interact_dispatch_active = true
    local started = pcall(function()
        -- (ActionType, IsToggle, bSkipAnimation). 1.1 added the third one and
        -- UE4SS refuses a call that leaves out a declared parameter.
        component:StartTriggerInteract(
            PRIMARY_INTERACT_ACTION_TYPE,
            false,
            false
        )
    end)
    local ended = pcall(function()
        component:EndTriggerInteract(PRIMARY_INTERACT_ACTION_TYPE)
    end)
    self.mounted_interact_dispatch_active = false
    if started then
        helicopter.mounted_interact_dispatches =
            helicopter.mounted_interact_dispatches + 1
    else
        helicopter.mounted_interact_dispatch_failures =
            helicopter.mounted_interact_dispatch_failures + 1
    end
    -- The selected component probe, both capsule overlap enumerations and the
    -- reverse rider lookup below exist only to explain this INFO event. Keep
    -- them out of the production tap path when diagnostics and metrics are off.
    if self:mounted_interact_diagnostics_enabled() then
        local probe = self:mounted_interact_probe(component)
        local player_census = self:capsule_overlap_census(self.player)
        local zoe_census = self:capsule_overlap_census(self.zoe)
        self.logger:emit("INFO", "helicopter_mounted_interact_dispatched", {
            candidates = probe.candidates,
            dispatch_target = self.last_mounted_interact_dispatch_target,
            interact_enabled = probe.interact_enabled,
            disable_flags = probe.disable_flags,
            player_capsule_profile = probe.player_capsule_profile,
            zoe_capsule_profile = probe.zoe_capsule_profile,
            player_overlaps = player_census.total,
            player_interact_overlaps = player_census.interactive,
            zoe_overlaps = zoe_census.total,
            zoe_interact_overlaps = zoe_census.interactive,
            first_interactive = zoe_census.first_interactive ~= "none"
                and zoe_census.first_interactive
                or player_census.first_interactive,
            rider_resolution = self:rider_resolution_probe(),
            held_ms = math.floor(
                (cycle.held_seconds or 0.0) * 1000.0 + 0.5
            ),
            start_ok = started,
            end_ok = ended,
        })
    end
    return started
end

-- 진단 프로브. 후보 수집(오버랩)과 입력 전달 중 어느 쪽이 죽어 있는지를
-- 한 번의 실게임 탭으로 판별하기 위한 읽기 전용 스냅샷이다. 후보 수가
-- 0 이면 수집 결함(충돌 프로파일 계열), 후보가 있는데 상호작용이 안 되면
-- 전달 결함이 확정된다.
-- InteractDisableFlags 판독. FFlagContainer 는 TMap<FName, bool> Flags
-- 하나이며 어떤 이름이든 true 로 남아 있으면 IsEnableInteract 가 false 다.
-- 반환은 { [이름 문자열] = boolean } 이고 판독 실패면 nil 이다.
function Interact:read_interact_disable_flags(component)
    local collected = nil
    pcall(function()
        local container = unwrap(component.InteractDisableFlags)
        if container == nil then
            return
        end
        local map = unwrap(container.Flags)
        if map == nil then
            return
        end
        local flags = {}
        if type(map) == "table" and type(map.ForEach) ~= "function" then
            for name, value in pairs(map) do
                flags[reflected_value_text(name)] = unwrap(value) == true
            end
            collected = flags
        elseif type(map.ForEach) == "function" then
            map:ForEach(function(key, value)
                flags[reflected_value_text(key)] = unwrap(value) == true
            end)
            collected = flags
        end
    end)
    return collected
end

function Interact:interact_disable_flags_text(flags)
    if type(flags) ~= "table" then
        return "unreadable"
    end
    local parts = {}
    for name, value in pairs(flags) do
        parts[#parts + 1] = tostring(name) .. "=" .. tostring(value)
    end
    if #parts == 0 then
        return "none"
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

-- 탑승 진입이 남긴 인터랙트 비활성 플래그를 정확히 해제한다. 도보에서는
-- 상호작용 훅이 발화하므로 IsEnableInteract 는 true 인데, 2026-08-20
-- 실게임 baseline 4회 전부 탑승 확정 시점에 false 였다. 휴먼 파트너
-- 탑승은 스톡 재활성 경로가 실행되지 않는 계열이므로, 확정 시점에
-- true 로 관찰된 그 이름들만 세션 목록에 담아 해제하고, 이후에는 같은
-- 이름이 재설정될 때만 다시 해제한다. RMB 조준처럼 세션 중 새로
-- 나타나는 이름은 목록에 없으므로 그대로 존중되고, 하차 후에는 아무
-- 것도 복구하지 않아 스톡 경로가 자기 플래그를 그대로 소유한다.
function Interact:clear_mounted_interact_disable_flags(reason)
    local helicopter = self.root.helicopter
    local component = self.player_interact_component
    if not self:is_valid(component) then
        return false
    end
    local ok, value = reflected_call(component, "IsEnableInteract")
    if ok and unwrap(value) == true then
        return false
    end
    local flags = self:read_interact_disable_flags(component)
    local names = {}
    if type(flags) == "table" then
        for name, flagged in pairs(flags) do
            if flagged == true then
                names[#names + 1] = name
            end
        end
        table.sort(names)
    end
    local entry_set = self.mounted_interact_cleared_flags
    local first_call = entry_set == nil
    if first_call then
        entry_set = {}
        self.mounted_interact_cleared_flags = entry_set
    end
    local cleared = {}
    for _, name in ipairs(names) do
        if first_call or entry_set[name] == true then
            local flag_name = name
            local fname = self.ue:fname(name)
            if fname.ok and fname.value ~= nil then
                flag_name = fname.value
            end
            local dispatched = pcall(function()
                component:SetEnableInteractByFlagName(flag_name, true, false)
            end)
            if dispatched then
                entry_set[name] = true
                cleared[#cleared + 1] = name
            end
        end
    end
    local default_slot_used = false
    local after_ok, after_value = reflected_call(component, "IsEnableInteract")
    local after = after_ok and unwrap(after_value) == true
    if not after and #cleared == 0 then
        -- 이름 있는 차단자가 관찰되지 않는데도 비활성이면 기본 슬롯을
        -- 해제한다. 0.6.2 실게임이 차단자가 바로 이 무명 기본 슬롯임을
        -- 증명했으므로(TMap 에 안 보임), 첫 호출 1회 제한은 스톡이
        -- 탑승 후 그 슬롯을 다시 잠그면 조용히 영구 비활성이 되는
        -- 구조적 구멍이었다 - 호출 케이던스는 호출자(탑승 확정·탭·
        -- 0.5초 감시견)가 이미 묶고, 이미 활성이면 위의 조기 반환이
        -- 스팸을 막는다.
        default_slot_used = pcall(function()
            component:SetEnableInteract(true, false)
        end)
        local retry_ok, retry_value =
            reflected_call(component, "IsEnableInteract")
        after = retry_ok and unwrap(retry_value) == true
    end
    if #cleared > 0 or default_slot_used then
        helicopter.mounted_interact_flag_clears =
            (helicopter.mounted_interact_flag_clears or 0) + #cleared
        self.logger:emit("INFO", "helicopter_mounted_interact_flags_cleared", {
            reason = reason or "unspecified",
            flags_before = self:interact_disable_flags_text(flags),
            cleared = #cleared > 0
                and table.concat(cleared, ",") or "none",
            default_slot_used = default_slot_used,
            interact_enabled_after = after == true,
        })
    end
    if not after then
        -- 침묵 금지: 해제가 끝났는데도 비활성이면 그 자체가 다음
        -- 수선의 결정 근거다.
        self.logger:emit("WARN", "helicopter_mounted_interact_still_disabled", {
            cleared_count = #cleared,
            default_slot_used = default_slot_used,
            first_call = first_call,
            flags_before = self:interact_disable_flags_text(flags),
            reason = reason or "unspecified",
        })
    end
    return after == true
end

function Interact:ride_components()
    self.rider_component = self:is_valid(self.rider_component)
        and self.rider_component
        or self:get_component(self.player, RIDER_COMPONENT_CLASS)
    self.ride_marker = self:is_valid(self.ride_marker)
        and self.ride_marker
        or self:create_session_ride_marker()
    self:create_session_ride_interact_component()
    self:create_session_player_interact_sphere()
    return self.rider_component, self.ride_marker, self:zoe_static_parameter()
end

-- 탑승 상호작용의 바닐라 의미론 복원(0.7.5). 탑승이 시작되면 스톡
-- 인디케이터 캔버스 OnRide 가 "탈것 액터"의 PalInteractComponent 에
-- 델리게이트를 바인딩한다(위젯 해독 L379002-05: GetComponentByClass
-- pc=PalInteractComponent on RideActor). 조이는 NPC 라 그 컴포넌트가
-- 없어 바인딩이 비었고, 탑승 중 상호작용 후보 수집이 구조적으로 0
-- 이었다(0.7.4 인구조사: 플레이어 쪽 enabled=true 인데 candidates=0
-- 지속). 탈것에 컴포넌트를 달아 스톡 경로가 스스로 바인딩하게 한다.
function Interact:create_session_ride_interact_component()
    if not self:is_valid(self.zoe) then
        return nil
    end
    if self:is_valid(self.zoe_interact_component) then
        return self.zoe_interact_component
    end
    local component = self:get_component(self.zoe, INTERACT_COMPONENT_CLASS)
    local created = component == nil
    if created then
        local class = self:get_component_class(INTERACT_COMPONENT_CLASS)
        local added, result = self:add_component(self.zoe, class)
        if added == nil then
            self.logger:result("ERROR", "helicopter_ride_interact_create_failed", result)
            return nil
        end
        component = added
    end
    self.zoe_interact_component = component
    self.logger:emit("INFO", "helicopter_ride_interact_component_ready", { created = created })
    return component
end

-- 탑승 F 상호작용 범위 실험(0.8.12): CONFIG.mounted_interact_sphere_radius
-- 주석의 근거 참조. LiftedupPawn(GTC8=21) 타입, SystemVolume(GTC5=18)
-- 만 Overlap(1), 나머지 전 채널 Ignore(0), QueryOnly(1).
function Interact:create_session_player_interact_sphere()
    if not self:is_valid(self.player) then
        return nil
    end
    if self:is_valid(self.player_interact_sphere) then
        return self.player_interact_sphere
    end
    local sphere, created =
        self:add_component(self.player, self:get_component_class(SPHERE_COMPONENT_CLASS))
    if sphere == nil then
        self.logger:result("WARN", "helicopter_player_interact_sphere_create_failed", created)
        return nil
    end
    local radius = CONFIG.mounted_interact_sphere_radius
    -- 채널 협소화가 반지름 확장보다 먼저다. 부분 구성은 기본
    -- 프로파일(OverlapAllDynamic)의 광역 구체를 남기므로 실패 시
    -- 전부-아니면-전무로 파괴한다(라이드 마커 전례).
    local configured = pcall(function()
        sphere:SetCollisionEnabled(1)
        sphere:SetCollisionObjectType(21)
        sphere:SetCollisionResponseToAllChannels(0)
        sphere:SetCollisionResponseToChannel(18, 1)
        sphere:SetGenerateOverlapEvents(true)
        sphere:SetSphereRadius(radius, true)
    end)
    if not configured then
        self:destroy_component(sphere)
        self.logger:emit(
            "WARN",
            "helicopter_player_interact_sphere_config_failed",
            { radius = radius }
        )
        return nil
    end
    self.player_interact_sphere = sphere
    self.logger:emit("INFO", "helicopter_player_interact_sphere_ready", {
        configured = configured,
        radius = radius,
    })
    return sphere
end

function Interact:destroy_session_player_interact_sphere()
    local sphere = self.player_interact_sphere
    self.player_interact_sphere = nil
    if self:is_valid(sphere) then
        pcall(function()
            sphere:K2_DetachFromComponent(1, 1, 1, false)
        end)
        self:destroy_component(sphere)
    end
end

-- 탈것 쪽 컴포넌트 활성 유지(0.5초 감시견 경로). 스톡 재잠금은 침묵
-- 없이 인구조사가 잡는다.
function Interact:ensure_ride_interact_enabled()
    local component = self.zoe_interact_component
    if not self:is_valid(component) then
        return
    end
    local ok, enabled = reflected_call(component, "IsEnableInteract")
    if ok and unwrap(enabled) == true then
        return
    end
    pcall(function()
        component:SetEnableInteract(true, false)
    end)
end

return Interact
