-- Direction of the player arrow on the map while riding.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local STATES = Constants.STATES
local comparable_text = Support.comparable_text
local log_enabled, reflected_call = Support.log_enabled, Support.reflected_call
local unwrap = Support.unwrap

local MapHeading = {}

-- 스톡 지도 아이콘의 UpdateMapInfo 는 SelectRotator(폰 ActorRotation,
-- MapInfo 회전, Is Local)의 Yaw 를 자식 Arrow 각도에 쓴다 (2026-08-19
-- 바이트코드 전수 해독). 탑승 중 폰 회전은 기체의 시각적 방향과 갈라져
-- 지도 방향이 틀린다. 이 BP 스크립트 훅은 post 콜백이 이 UE4SS 빌드에서
-- 발화하지 않으므로(run11 계측: before_bridge N회·after 0회 — 과거의
-- "미발화 = 갱신 경로 아님" 판정은 그 오독) pre 훅으로 잡고, 탑승 중이면
-- 아이콘의 Is Local 을 잠깐 꺼서 본문이 원격 분기 — 즉 native map_info
-- 훅이 이미 기체 방향으로 교정한 MapInfo 회전 — 를 그리게 한다. 위젯
-- 각도를 Lua 가 직접 쓰지 않으므로 쓰기 경합·인스턴스 캐시·유지 루프가
-- 구조적으로 불필요하다 (아이콘은 지도를 열 때마다 파괴·재생성되어
-- 어떤 인스턴스 캐시도 고아를 향하게 된다 — Setup Player Icon 해독).
local MAP_ICON_PLAYER_PACKAGE =
    "/Game/Pal/Blueprint/UI/UserInterface/Map/WBP_Map_IconPlayer"

local MAP_ICON_PLAYER_HOOK = {
    key = "zsf_helicopter_map_icon_heading",
    path = MAP_ICON_PLAYER_PACKAGE
        .. ".WBP_Map_IconPlayer_C:UpdateMapInfo",
}

-- 2026-08-20 위젯 재해독: 화살표 각도 기록자는 UpdateMapInfo 하나가
-- 아니다. SetPlayerStateMapInfo 가 같은 SelectRotator(폰 ActorRotation,
-- MapInfo 회전, Is Local) 패턴으로 Arrow 각도를 약 2 Hz 로 다시 쓴다 —
-- GetPlayerInfoForMap 반환을 받는 실제 고빈도 소비자가 이 함수라서,
-- run13 의 "편집이 소비되는데 화살표 불변"은 이 미훅 기록자가 즉시
-- 폰 회전으로 덮어쓴 결과였다. 두 함수 본문이 동일 패턴이므로 같은
-- pre 훅(파라미터 회전 편집 + Is Local 플립)을 공유한다.
local MAP_ICON_STATE_HOOK = {
    key = "zsf_helicopter_map_icon_state_heading",
    path = MAP_ICON_PLAYER_PACKAGE
        .. ".WBP_Map_IconPlayer_C:SetPlayerStateMapInfo",
}

-- 지도 데이터 소스. 지도 화면의 Update Player Icon 이 매 갱신마다
-- PalPlayerState:GetPlayerInfoForMap 반환 Transform 을 아이콘 위치에,
-- 그 회전을 (Is Local 이 꺼진 아이콘의) Arrow 각도에 쓴다. 네이티브
-- 함수라 post 훅이 확실히 발화하며, 반환 구조체의 회전만 기체 방향으로
-- 바꾸면 스톡 파이프라인이 스스로 우리 값을 그린다.
local PLAYER_MAP_INFO_HOOK = {
    key = "zsf_helicopter_player_map_info",
    path = "/Script/Pal.PalPlayerState:GetPlayerInfoForMap",
}

-- 스톡 지도 아이콘 갱신 직후, 탑승 중이면 로컬 화살표 각도만 기체의
-- 시각적 방향(VisualProxy yaw)으로 덮는다. 스톡 위젯 패키지·다른 플레이어
-- 아이콘·비탑승 동작은 그대로다. 이 훅은 지도 UI 가 아이콘을 갱신할 때만
-- 발화하므로 평시 비용이 없다. 금지 경로 준수: 플레이어/조이의 실제
-- ActorRotation 은 읽지도 쓰지도 않는다 — 프록시는 모드 소유 시각
-- 액터이며 그 방향이 곧 화면의 기체 방향이다.
-- 프로브: 훅이 발화하는지, 어느 지점에서 빠지는지, 쓰기가 실패하는지를
-- 세대당 결과별 1회 로그로 남긴다. 2026-08-18 실게임에서 정렬 성공 로그가
-- 0회였는데 실패가 전혀 보이지 않아 원인(미발화 vs 조용한 실패)을 구분할
-- 수 없었다.
function MapHeading:record_map_icon_probe(outcome, detail)
    if type(self.map_icon_probe_logged) ~= "table"
        or self.map_icon_probe_generation ~= self.root.actor_generation
    then
        self.map_icon_probe_logged = {}
        self.map_icon_probe_counts = {}
        self.map_icon_probe_generation = self.root.actor_generation
    end
    if type(self.map_icon_probe_counts) ~= "table" then
        self.map_icon_probe_counts = {}
    end
    self.map_icon_probe_counts[outcome] =
        (self.map_icon_probe_counts[outcome] or 0) + 1
    if self.map_icon_probe_logged[outcome] == true then
        return
    end
    self.map_icon_probe_logged[outcome] = true
    self.logger:emit("INFO", "helicopter_map_icon_probe", {
        detail = detail or "none",
        outcome = outcome,
        state = tostring(self.state),
    })
end

-- 결과별 누적 수를 "이름=수,..." 로 요약한다. 어떤 갱신 경로가 몇 번
-- 스킵·교정됐는지가 지도 간헐 결함 판정의 핵심 수치다.
function MapHeading:map_icon_probe_counts_text()
    local counts = self.map_icon_probe_counts
    if type(counts) ~= "table" then
        return "none"
    end
    local parts = {}
    for outcome, count in pairs(counts) do
        parts[#parts + 1] = tostring(outcome) .. "=" .. tostring(count)
    end
    if #parts == 0 then
        return "none"
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

-- UpdateMapInfo pre 훅. 탑승 중 로컬 아이콘에 두 가지를 함께 한다.
-- (1) MapInfo 파라미터의 Transform 회전을 기체 방향으로 직접 편집 —
-- 본문이 읽는 바로 그 프레임 메모리라, 전파가 실증되지 않은 네이티브
-- 반환 편집(run13: overridden 발화에도 화살표 불변)과 달리 소비가
-- 구조적으로 보장된다. (2) Is Local 을 본문 실행 동안만 꺼서
-- SelectRotator 가 그 (교정된) 파라미터 회전 분기를 타게 한다. 두 쓰기
-- 모두 직후 재독으로 실제 반영을 검증해 결과별 프로브로 남긴다 —
-- run13 은 "적용 로그는 찍히는데 화면 불변"이었으므로, 쓰기 유효성
-- 자체를 로그가 증명해야 한다. 0ms 예약이 플래그를 복원하고, 비-PvP
-- 에서 Is Local 의 다른 소비자는 없다(바이트코드 전수 확인). 위젯
-- 각도·인스턴스 캐시는 일절 만지지 않는다.
function MapHeading:on_map_icon_update_begin(
    widget_parameter,
    map_info_parameter
)
    if not self.active
        or self.state ~= STATES.MOUNTED
    then
        self:record_map_icon_probe("not_mounted")
        return nil
    end
    -- 생존 신고: 네이티브 쪽 1 Hz 프로브가 이 시각의 정체(>3초)를
    -- "위젯 훅 조용히 사망" 서명으로 승격한다.
    self.map_icon_widget_hook_last_fired_at = self:clock_now()
    local widget = unwrap(widget_parameter)
    if widget == nil or not self:is_valid(widget) then
        self:record_map_icon_probe("widget_missing")
        return nil
    end
    -- 아이콘 신원은 Is Local 이 아니라 MapInfo 의 PlayerName 으로
    -- 판별한다. 2026-08-20 실게임("한참 기다리면 한 번 정도 수정")의
    -- 원인: 로컬 아이콘이 Is Local=false 상태로 갱신되는 호출(생성 직후
    -- 등)을 종전 코드가 원격으로 오인해 스킵했고, 그 스킵된 본문은
    -- 보정 없는 스톡 MapInfo 회전을 그대로 그렸다. 이름이 로컬
    -- 플레이어와 다를 때만 진짜 원격이다(이름을 못 읽으면 단일
    -- 플레이어로 간주하고 진행).
    local info_name = nil
    pcall(function()
        local info = unwrap(map_info_parameter)
        if info ~= nil then
            info_name = comparable_text(info.PlayerName)
        end
    end)
    -- 깨끗한 문자열 불일치만 원격이다. 어느 쪽이든 래퍼 문자열로만
    -- 읽히면 판별 불가 = 로컬로 진행한다(0.7.4 실게임: 이 판독이
    -- 래퍼로 나와 로컬 아이콘을 원격으로 오판, 보정 전면 스킵). 협동
    -- 원격 보호는 네이티브 훅의 로컬 확정 게이트가 담당한다.
    local local_name = comparable_text(self.mounted_player_name)
    if type(local_name) == "string" and local_name ~= ""
        and type(info_name) == "string" and info_name ~= ""
        and info_name ~= local_name
    then
        self:record_map_icon_probe("remote_icon")
        return nil
    end
    local heading_probe = {}
    local heading_yaw = self:mounted_map_heading(heading_probe)
    if heading_yaw == nil then
        self:record_map_icon_probe("heading_unavailable")
        return nil
    end
    -- 보정 프로브: UpdateMapInfo(~0.5 Hz)와 SetPlayerStateMapInfo(~2 Hz)
    -- 가 함께 이 훅을 지나므로 1초 스로틀로 기록한다. 화살표가 상수만큼
    -- 어긋나면 이 줄과 사용자 관찰의 대조가 그 상수와 소스를 즉시
    -- 특정한다. player_actor_yaw 는 스톡 Is Local 분기가 그렸을 값
    -- (폰 ActorRotation)이다.
    local helicopter = self.root.helicopter
    local flips = (helicopter.map_icon_local_flips or 0) + 1
    local probe_now = self:clock_now()
    if probe_now >= (self.next_map_heading_probe_log_at or 0.0) then
        self.next_map_heading_probe_log_at = probe_now + 1.0
        self.logger:emit("INFO", "helicopter_map_heading_probe", {
            control_yaw = heading_probe.control_yaw or "unavailable",
            visual_component_yaw =
                heading_probe.visual_component_yaw or "unavailable",
            player_actor_yaw = heading_probe.player_actor_yaw or "unavailable",
            proxy_actor_yaw = heading_probe.proxy_actor_yaw or "unavailable",
            source = heading_probe.source or "unavailable",
            outcomes = self:map_icon_probe_counts_text(),
            written_yaw = math.floor(heading_yaw + 0.5),
        })
    end
    local half = math.rad(heading_yaw) * 0.5
    local sin_half = math.sin(half)
    local cos_half = math.cos(half)
    local param_verified = false
    pcall(function()
        local info = unwrap(map_info_parameter)
        if info == nil then
            return
        end
        local transform = unwrap(info.Transform)
        local rotation = transform ~= nil and unwrap(transform.Rotation)
            or nil
        if rotation == nil then
            return
        end
        rotation.X = 0.0
        rotation.Y = 0.0
        rotation.Z = sin_half
        rotation.W = cos_half
        -- 새 래퍼 체인으로 재독해 캐시가 아닌 실제 메모리를 확인한다.
        local reread = unwrap(unwrap(info.Transform).Rotation)
        local observed = reread ~= nil and tonumber(reread.Z) or nil
        param_verified = observed ~= nil
            and math.abs(observed - sin_half) < 0.01
    end)
    self:record_map_icon_probe(
        param_verified
            and "param_rotation_verified"
            or "param_rotation_ineffective"
    )
    -- Is Local 이 이미 꺼져 있는 호출은 본문이 그대로 (교정된) MapInfo
    -- 분기를 타므로 플립이 필요 없다. 켜져 있을 때만 본문 실행 동안
    -- 잠깐 끄고 0ms 예약이 복원한다.
    local is_local = nil
    pcall(function()
        is_local = unwrap(widget["Is Local"])
    end)
    if is_local ~= true then
        self:record_map_icon_probe("param_only_local_off")
        return nil
    end
    local flip_verified = false
    pcall(function()
        widget["Is Local"] = false
        flip_verified = unwrap(widget["Is Local"]) == false
    end)
    if not flip_verified then
        self:record_map_icon_probe("local_flip_write_ineffective")
        return nil
    end
    helicopter.map_icon_local_flips = flips
    self:record_map_icon_probe("local_flip_applied")
    local service = self
    local previous_context = self.map_icon_local_restore_context
    if type(previous_context) == "table" then
        previous_context.retired = true
        previous_context.widget = nil
    end
    local restore_context = {
        retired = false,
        widget = widget,
    }
    self.map_icon_local_restore_context = restore_context
    local restore_scheduled = self.root.actions:schedule_unique(
        "zsf_map_icon_local_restore",
        0,
        self.root:make_runtime_token(self.root:next_action_id()),
        function()
            if restore_context.retired == true then
                return Result.ok(
                    false,
                    "map_icon_local_restore_retired",
                    "map_icon_local_flip"
                )
            end
            local restored = pcall(function()
                local restore_widget = restore_context.widget
                if service:is_valid(restore_widget) then
                    restore_widget["Is Local"] = true
                end
            end)
            restore_context.retired = true
            restore_context.widget = nil
            if service.map_icon_local_restore_context == restore_context then
                service.map_icon_local_restore_context = nil
            end
            if not restored then
                service:record_map_icon_probe("local_restore_failed")
            end
            return Result.ok(
                restored,
                "map_icon_local_restored",
                "map_icon_local_flip"
            )
        end
    )
    if not restore_scheduled.ok or restore_scheduled.value == false then
        pcall(function()
            if self:is_valid(restore_context.widget) then
                restore_context.widget["Is Local"] = true
            end
        end)
        restore_context.retired = true
        restore_context.widget = nil
        if self.map_icon_local_restore_context == restore_context then
            self.map_icon_local_restore_context = nil
        end
    end
    return nil
end

-- 탑승 중 지도 화살표가 가리켜야 할 yaw. 1순위 소스는 카메라
-- ControlRotation 이다 — 바닐라 날탈은 정지 중에도 탈것이 카메라
-- 방향으로 돌아서 화살표가 항상 카메라를 따르는데, 우리 기체 시각은
-- 수평속도 25 초과에서만 2.0/3.2 이중 interp 로 카메라를 뒤늦게 쫓고
-- 호버링에서는 마지막 이동 방향에 동결된다. 2026-08-20 실게임 판정
-- ("맞을 때도 있고 아닐 때도 있다")의 정체가 바로 이 시각 소스의
-- 지연·동결이었다. run14 의 ControlRotation 기각은 당시 미훅
-- SetPlayerStateMapInfo 가 폰 회전으로 화살표를 덮어쓰던 시기의 오염된
-- 판정이라 무효다(둘 다 훅된 지금은 기록값이 그대로 그려짐을 프로브로
-- 확인). 컨트롤러가 없으면 기체 시각, 그다음 프록시 액터 yaw 로
-- 폴백한다. probe 테이블이 오면 후보 각도들을 채워 진단에 쓴다.
-- 이동 판정 히스테리시스. 시각 기체는 수평 속도 25 이상에서만 카메라를
-- 쫓으므로 그 경계를 감싸는 진입 30 / 이탈 20 으로 화살표 소스가
-- 경계에서 깜빡이지 않게 한다.
local MAP_HEADING_VELOCITY_ENTER = 30.0

local MAP_HEADING_VELOCITY_EXIT = 20.0

local function shortest_arc_delta(from_yaw, to_yaw)
    local delta = (to_yaw - from_yaw) % 360.0
    if delta > 180.0 then
        delta = delta - 360.0
    end
    return delta
end

function MapHeading:mounted_map_heading(probe)
    local heading_yaw = nil
    local heading_source = nil
    -- 이동 중에는 화살표가 실제 비행 방향(속도 벡터)이어야 한다. 이
    -- 기체는 바닐라 비행 탈것과 달리 정지 중 카메라로 기수를 돌리지
    -- 않고(속도 25 미만 무추적 + 이중 보간 지연) 카메라는 자유 궤도라,
    -- 카메라 요를 쓰면 "보는 방향"이지 "가는 방향"이 아니다(0.6.3 의
    -- 미판정 결함). 정지 중에만 바닐라 의미론대로 카메라 요를 쓴다.
    pcall(function()
        local velocity_pawn = nil
        if self:is_valid(self.player) then
            velocity_pawn = self.player
        elseif self:is_valid(self.zoe) then
            velocity_pawn = self.zoe
        end
        if velocity_pawn == nil then
            return
        end
        local called, velocity = reflected_call(velocity_pawn, "GetVelocity")
        velocity = unwrap(velocity)
        if not called or velocity == nil then
            return
        end
        local vx = tonumber(unwrap(velocity.X))
        local vy = tonumber(unwrap(velocity.Y))
        if vx == nil or vy == nil then
            return
        end
        local horizontal_speed = math.sqrt(vx * vx + vy * vy)
        if probe ~= nil then
            probe.horizontal_speed = math.floor(horizontal_speed + 0.5)
        end
        local moving = self.map_heading_regime == "velocity"
        if moving then
            moving = horizontal_speed >= MAP_HEADING_VELOCITY_EXIT
        else
            moving = horizontal_speed >= MAP_HEADING_VELOCITY_ENTER
        end
        self.map_heading_regime = moving and "velocity" or "stationary"
        if moving then
            local velocity_yaw = math.deg(math.atan(vy, vx))
            if probe ~= nil then
                probe.velocity_yaw = math.floor(velocity_yaw + 0.5)
            end
            heading_yaw = velocity_yaw
            heading_source = "velocity"
        end
    end)
    if heading_yaw == nil or probe ~= nil then
        pcall(function()
            if self:is_valid(self.player_controller) then
                local called, control = reflected_call(
                    self.player_controller,
                    "GetControlRotation"
                )
                control = unwrap(control)
                if called and control ~= nil then
                    local control_yaw = tonumber(control.Yaw)
                    if probe ~= nil and control_yaw ~= nil then
                        probe.control_yaw = math.floor(control_yaw + 0.5)
                    end
                    if control_yaw ~= nil and heading_yaw == nil then
                        heading_yaw = control_yaw
                        heading_source = "control_rotation"
                    end
                end
            end
        end)
    end
    if heading_yaw == nil or probe ~= nil then
        pcall(function()
            if self:is_valid(self.helicopter_visual) then
                local rotation = self.helicopter_visual:K2_GetComponentRotation()
                local yaw = tonumber(rotation.Yaw)
                if yaw ~= nil then
                    if probe ~= nil then
                        probe.visual_component_yaw = math.floor(yaw + 0.5)
                    end
                    if heading_yaw == nil then
                        heading_yaw = yaw
                        heading_source = "visual_component"
                    end
                end
            end
        end)
    end
    -- The proxy actor's yaw is a real fallback, not a probe-only value. The
    -- probe==nil data path (GetPlayerInfoForMap) must reach the same answer
    -- as the icon hook when the visual component and controller reads fail.
    if heading_yaw == nil then
        pcall(function()
            local proxy = self.controller_actor
            if self:is_valid(proxy) then
                local rotation = proxy:K2_GetActorRotation()
                local yaw = tonumber(rotation.Yaw)
                if yaw ~= nil then
                    heading_yaw = yaw
                    heading_source = "proxy_actor"
                end
            end
        end)
    end
    if probe ~= nil then
        probe.source = heading_source or "unavailable"
        pcall(function()
            local proxy = self.controller_actor
            if self:is_valid(proxy) then
                local rotation = proxy:K2_GetActorRotation()
                probe.proxy_actor_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        pcall(function()
            if self:is_valid(self.player) then
                local rotation = self.player:K2_GetActorRotation()
                probe.player_actor_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        -- 소유자 판별(0.8.0): 폰 요가 조이 루트를 상수 오프셋으로
        -- 따르면 부착 합성(쓰기 소유 안전), 카메라를 표본마다 따르면
        -- 살아있는 기록자(억제 필요), 무상관이면 자유(최안전).
        pcall(function()
            if self:is_valid(self.zoe) then
                local rotation = self.zoe:K2_GetActorRotation()
                probe.zoe_root_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        pcall(function()
            if self:is_valid(self.ride_marker) then
                local rotation = self.ride_marker:K2_GetComponentRotation()
                probe.marker_component_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        if type(probe.player_actor_yaw) == "number"
            and type(probe.zoe_root_yaw) == "number"
        then
            probe.pawn_vs_zoe_delta = math.floor(
                shortest_arc_delta(
                    probe.zoe_root_yaw,
                    probe.player_actor_yaw
                ) + 0.5
            )
        end
    end
    return heading_yaw
end

-- 소스 수준 방향 수리(0.8.0, 사용자 지시 "덮어씌우는 방식 말고 현재
-- 방향을 읽을 수 있게"): 탑승 중 로컬 폰의 ActorRotation 요 자체가
-- 체제 게이트 방향(이동=속도/정지=카메라)을 실도록 매 틱 쓴다. 스톡
-- 지도 위젯의 로컬 분기(SelectRotator 의 폰 ActorRotation)가 훅 없이
-- 진실을 그리게 하는 유일한 길이다. 과거의 "폰 회전 쓰기 금지"는
-- 두 겹이었다: 읽기 금지는 "폰 요가 틀린 값"이라는 측정(이 수리가
-- 그 전제 자체를 바꾼다), 쓰기 금지는 비지도 계보(0.4.1 100ms 덮어
-- 쓰기·P2 조준 스냅)의 상속 예방이며 2d5df8a 선례가 범위 한정
-- 해제의 적법 절차를 확립했다. 안전 계약: 요만(피치·롤 보존), MOUNTED
-- 동안만(이탈 즉시 구조적 정지), 검증 재판독, 그리고 네이티브 기록자
-- 와의 싸움 금지 - 되돌림·검증실패가 누적되면 세션 내 자가비활성
-- 하고 기존 훅 벨트(이번 릴리스 유지)가 화살표를 계속 담당한다.
-- 컨트롤 회전 쓰기는 여전히 영구 금지(카메라 입력이자 정지 체제의
-- 판독 소스 - 원장이 토큰으로 봉인).
local PAWN_HEADING_CONVERGED_DEGREES = 1.5

local PAWN_HEADING_VERIFY_DEGREES = 2.0
local PAWN_HEADING_REVERT_DEGREES = 15.0
local PAWN_HEADING_MAX_VERIFY_FAILURES = 5
local PAWN_HEADING_MAX_REVERTS = 10

-- 틱당 최대 회전(도). 체제 전환(속도<->카메라)의 급반전을 완만하게
-- 만든다(2026-08-22 사용자: "방향이 확확 바뀌네" - 10Hz x30도 =
-- 300도/초, 180도 반전에 0.6초).
local PAWN_HEADING_SLEW_DEGREES = 30.0

function MapHeading:sync_mounted_pawn_heading(now)
    if not self.active
        or self.state ~= STATES.MOUNTED
    then
        return
    end
    local sync = self.pawn_heading_sync
    if sync ~= nil and sync.session_token ~= self.session_token then
        -- Revert/verification failures belong to one summoned helicopter.
        -- A later summon must probe its own player and native rotation owner.
        self.pawn_heading_sync = nil
        sync = nil
    end
    if sync ~= nil and sync.disabled then
        return
    end
    if not self:is_valid(self.player) then
        return
    end
    if sync == nil then
        sync = {
            session_token = self.session_token,
            converged = 0,
            disabled = false,
            last_written_yaw = nil,
            next_probe_at = 0.0,
            reverts = 0,
            verify_failures = 0,
            writes = 0,
        }
        self.pawn_heading_sync = sync
    end
    local heading = self:mounted_map_heading(nil)
    if heading == nil then
        return
    end
    local read_ok, before = pcall(function()
        return self.player:K2_GetActorRotation()
    end)
    if not read_ok or before == nil then
        return
    end
    local before_yaw = tonumber(unwrap(before.Yaw))
    local before_pitch = tonumber(unwrap(before.Pitch)) or 0.0
    local before_roll = tonumber(unwrap(before.Roll)) or 0.0
    if before_yaw == nil then
        return
    end
    -- 되돌림 감지: 직전 검증 쓰기와 현재 판독의 괴리가 크면 살아있는
    -- 네이티브 기록자가 사이에서 되돌린 것이다(싸움 금지 - 누적 시
    -- 자가비활성, 다음 수선은 억제 스위치 증거 기반으로).
    if sync.last_written_yaw ~= nil
        and math.abs(shortest_arc_delta(sync.last_written_yaw, before_yaw))
            > PAWN_HEADING_REVERT_DEGREES
    then
        sync.reverts = sync.reverts + 1
    end
    local emit_probe = false
    if log_enabled(self.logger, "INFO") then
        local probe_now = tonumber(now) or self:clock_now()
        emit_probe = probe_now >= (sync.next_probe_at or 0.0)
        if emit_probe then
            sync.next_probe_at = probe_now + 1.0
        end
    end
    local delta = shortest_arc_delta(before_yaw, heading)
    local after_yaw = before_yaw
    if math.abs(delta) <= PAWN_HEADING_CONVERGED_DEGREES then
        sync.converged = sync.converged + 1
    else
        -- 슬루 제한: 목표를 향해 틱당 최대 30도씩만 돈다.
        local step = delta
        if step > PAWN_HEADING_SLEW_DEGREES then
            step = PAWN_HEADING_SLEW_DEGREES
        elseif step < -PAWN_HEADING_SLEW_DEGREES then
            step = -PAWN_HEADING_SLEW_DEGREES
        end
        local target_step_yaw = before_yaw + step
        local wrote = pcall(function()
            self.player:K2_SetActorRotation({
                Pitch = before_pitch,
                Yaw = target_step_yaw,
                Roll = before_roll,
            }, false)
        end)
        -- 검증 재판독(반환값 불신 - 이 빌드의 래퍼 선례).
        local verify_ok, after = pcall(function()
            return self.player:K2_GetActorRotation()
        end)
        after_yaw = verify_ok and after ~= nil
            and tonumber(unwrap(after.Yaw)) or nil
        if wrote and after_yaw ~= nil
            and math.abs(shortest_arc_delta(after_yaw, target_step_yaw))
                <= PAWN_HEADING_VERIFY_DEGREES
        then
            sync.writes = sync.writes + 1
            sync.last_written_yaw = after_yaw
        else
            sync.verify_failures = sync.verify_failures + 1
            after_yaw = after_yaw or before_yaw
        end
    end
    if not sync.disabled
        and (sync.verify_failures >= PAWN_HEADING_MAX_VERIFY_FAILURES
            or sync.reverts >= PAWN_HEADING_MAX_REVERTS)
    then
        sync.disabled = true
        self.logger:emit("WARN", "helicopter_pawn_heading_sync_disabled", {
            reverts = sync.reverts,
            verify_failures = sync.verify_failures,
        })
    end
    if emit_probe then
        self.logger:emit("INFO", "helicopter_pawn_heading_sync", {
            converged = sync.converged,
            delta_after = after_yaw ~= nil
                and math.floor(
                    shortest_arc_delta(after_yaw, heading) + 0.5)
                or "unreadable",
            pawn_yaw_before = math.floor(before_yaw + 0.5),
            reverts = sync.reverts,
            target_yaw = math.floor(heading + 0.5),
            verify_failures = sync.verify_failures,
            writes = sync.writes,
        })
    end
end

-- 지도 데이터 소스 교정. 탑승 중 GetPlayerInfoForMap 의 반환 Transform
-- 회전을 기체 방향(ControlRotation yaw)으로 바꾼다. 로컬 플레이어의
-- 상태가 아니면 손대지 않는다(읽기 실패는 단일 플레이어로 간주하고
-- 진행). 위치·스케일·다른 필드는 무접촉.
function MapHeading:on_player_map_info(
    state_parameter,
    return_parameter
)
    if not self.active
        or self.state ~= STATES.MOUNTED
        or return_parameter == nil
    then
        return nil
    end
    -- 로컬 확정일 때만 덮어쓴다. 원격 PlayerState 는 컨트롤러가 무효로
    -- 읽히므로 과거의 "유효하고 다르면 원격" 검사는 협동에서 원격
    -- 아이콘까지 로컬 기수로 덮었다. 판별 불가는 건드리지 않는다 -
    -- 로컬 아이콘은 위젯 경로의 PlayerName 판별이 이중으로 잡는다.
    local local_confirmed = false
    pcall(function()
        local state = unwrap(state_parameter)
        if not self:is_valid(state) or not self:is_valid(self.player_controller) then
            return
        end
        local called, owner = pcall(function()
            return unwrap(state:GetPlayerController())
        end)
        if called and self:is_valid(owner)
            and self:is_same(owner, self.player_controller)
        then
            local_confirmed = true
        end
    end)
    if not local_confirmed then
        self:record_map_icon_probe("info_not_local_confirmed")
        return nil
    end
    -- 1 Hz 프로브 미러 + 위젯 훅 생존 감시: 위젯 훅이 클래스 재인스턴스
    -- 등으로 조용히 죽으면(R2) 네이티브 프로브만 남는다 - 그 서명을
    -- WARN 으로 승격해 다음 수선의 결정 근거로 만든다.
    local now_clock = self:clock_now()
    local probe = nil
    if now_clock ~= nil
        and now_clock >= (self.next_map_info_probe_at or 0)
    then
        self.next_map_info_probe_at = now_clock + 1.0
        probe = {}
    end
    local heading_yaw = self:mounted_map_heading(probe)
    if probe ~= nil then
        probe.written_yaw = heading_yaw ~= nil
            and math.floor(heading_yaw + 0.5) or "unavailable"
        self.logger:emit("INFO", "helicopter_map_info_heading_probe", probe)
        local widget_last = self.map_icon_widget_hook_last_fired_at
        local mount_serial = self.root.helicopter.mount_count
        if widget_last ~= nil
            and now_clock - widget_last > 3.0
            and self.map_icon_widget_silence_warned_at ~= mount_serial
        then
            self.map_icon_widget_silence_warned_at = mount_serial
            self.logger:emit("WARN", "helicopter_map_icon_widget_hook_silent", {
                seconds_since_widget_hook = math.floor(
                    now_clock - widget_last + 0.5),
            })
        end
    end
    if heading_yaw == nil then
        return nil
    end
    local helicopter = self.root.helicopter
    local edited = pcall(function()
        local info = unwrap(return_parameter)
        if info == nil then
            error("map info unavailable")
        end
        local transform = unwrap(info.Transform)
        if transform == nil then
            error("map transform unavailable")
        end
        local rotation = unwrap(transform.Rotation)
        if rotation == nil then
            error("map rotation unavailable")
        end
        local half = math.rad(heading_yaw) * 0.5
        rotation.X = 0.0
        rotation.Y = 0.0
        rotation.Z = math.sin(half)
        rotation.W = math.cos(half)
        local setter = return_parameter
            and return_parameter.set or nil
        if type(setter) == "function" then
            return_parameter:set(info)
        end
    end)
    if edited then
        if helicopter.map_info_logged_generation
            ~= self.root.actor_generation
        then
            helicopter.map_info_logged_generation =
                self.root.actor_generation
            self.logger:emit("INFO",
                "helicopter_map_info_rotation_overridden", {
                    applied_yaw = math.floor(heading_yaw + 0.5),
                    source = "mounted_map_heading_regime",
                })
        end
    else
        self:record_map_icon_probe("map_info_edit_failed")
    end
    return nil
end

function MapHeading:ensure_map_icon_hook()
    if self.map_icon_hook_installed == true then
        return Result.ok(false, "map_icon_hook_current", "helicopter_hooks")
    end
    local function register()
        -- pre 훅이다. BP 스크립트 훅의 post 콜백은 이 UE4SS 빌드에서
        -- 발화하지 않는다 (2026-08-19 run11 계측).
        return self.hooks:register_hook(
            MAP_ICON_PLAYER_HOOK.key,
            MAP_ICON_PLAYER_HOOK.path,
            function(...)
                return self:on_map_icon_update_begin(...)
            end
        )
    end
    -- 지도 위젯 BP 는 지연 로드된다. 등록 전에 클래스를 읽어 들여 첫
    -- 시도가 ERROR 소음 없이 성공하게 하고, 그래도 실패하면 다음 탑승
    -- 확정이 재시도한다.
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(
            MAP_ICON_PLAYER_PACKAGE .. ".WBP_Map_IconPlayer"
        )
    end
    -- 소스 교정 훅. 지도 데이터의 회전 자체를 바꿔 스톡이 우리 값을
    -- 그리게 한다 — 이게 핵심 승부처다.
    local info_hook = self.hooks:register_hook(
        PLAYER_MAP_INFO_HOOK.key,
        PLAYER_MAP_INFO_HOOK.path,
        nil,
        function(...)
            return self:on_player_map_info(...)
        end
    )
    if not info_hook.ok then
        self.logger:result(
            "WARN",
            "helicopter_player_map_info_hook_unavailable",
            info_hook,
            { gameplay_continues = true }
        )
    end
    local function accepted(result)
        -- A partial failure retries both hooks on the next boarding, so the
        -- half that already succeeded reports duplicate_registration; that
        -- duplicate means the live hook is already in place.
        return result.ok == true or result.code == "duplicate_registration"
    end
    local registered = register()
    -- 두 번째 화살표 기록자. 고빈도(~2 Hz) 쪽이라 이 훅이 빠지면 저빈도
    -- UpdateMapInfo 편집은 다음 SetPlayerStateMapInfo 호출이 폰 회전으로
    -- 즉시 덮어쓴다 (2026-08-20 실게임 판정의 직접 원인).
    local state_registered = self.hooks:register_hook(
        MAP_ICON_STATE_HOOK.key,
        MAP_ICON_STATE_HOOK.path,
        function(...)
            return self:on_map_icon_update_begin(...)
        end
    )
    if not accepted(state_registered) then
        self.logger:result(
            "WARN",
            "helicopter_map_icon_state_hook_unavailable",
            state_registered,
            { gameplay_continues = true }
        )
    end
    -- 네이티브 소스 훅도 설치 플래그에 포함한다. 빠지면 한 번의 등록
    -- 실패가 WARN 한 줄로 끝나고 재시도가 영원히 오지 않았다.
    self.map_icon_hook_installed = accepted(registered)
        and accepted(state_registered)
        and accepted(info_hook)
    if not accepted(registered) then
        self.logger:result(
            "WARN",
            "helicopter_map_icon_hook_unavailable",
            registered,
            { gameplay_continues = true }
        )
    end
    return registered
end

return MapHeading
