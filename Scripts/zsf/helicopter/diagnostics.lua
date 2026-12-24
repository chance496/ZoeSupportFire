-- Read-only diagnostics, written only at INFO level.
local Support = require("zsf.helicopter.support")
local CAPSULE_COMPONENT_CLASS =
    require("zsf.helicopter.constants").CAPSULE_COMPONENT_CLASS
local log_enabled, reflected_call = Support.log_enabled, Support.reflected_call
local unwrap = Support.unwrap

local Diagnostics = {}

function Diagnostics:mounted_performance_diagnostics_enabled()
    local explicit = nil
    if type(self.root) == "table" then
        explicit = self.root.performance_diagnostics_enabled
    end
    if type(explicit) == "boolean" then
        return explicit
    end
    return type(self.root) == "table"
        and self.root.performance_metrics_enabled == true
end

function Diagnostics:mounted_interact_probe(component)
    local probe = {
        candidates = "unavailable",
        interact_enabled = "unavailable",
        disable_flags = self:interact_disable_flags_text(
            self:read_interact_disable_flags(component)
        ),
        player_capsule_profile = self:capsule_profile_text(self.player),
        zoe_capsule_profile = self:capsule_profile_text(self.zoe),
    }
    pcall(function()
        local objects = component.InteractiveObjects
        if objects == nil then
            return
        end
        local count = 0
        if type(objects) == "table"
            and type(objects.ForEach) ~= "function"
        then
            for _ in pairs(objects) do
                count = count + 1
            end
        elseif type(objects.ForEach) == "function" then
            objects:ForEach(function()
                count = count + 1
            end)
        else
            return
        end
        probe.candidates = count
    end)
    local ok, value = reflected_call(component, "IsEnableInteract")
    if ok then
        probe.interact_enabled = unwrap(value) == true
    end
    return probe
end

function Diagnostics:capsule_profile_text(actor)
    local text = "unavailable"
    pcall(function()
        if not self:is_valid(actor) then
            return
        end
        local capsule = unwrap(
            self:get_component(actor, CAPSULE_COMPONENT_CLASS)
        )
        if not self:is_valid(capsule) then
            return
        end
        local name = unwrap(capsule:GetCollisionProfileName())
        if name == nil then
            return
        end
        local converted, value = pcall(function()
            return name:ToString()
        end)
        if converted and type(value) == "string" then
            text = value
        else
            text = tostring(name)
        end
    end)
    return text
end

-- 탭 시점 진단: 캡슐과 실제로 겹쳐 있는 프리미티브 수와 그중 상호작용
-- 트리거로 보이는 컴포넌트 수를 센다. enable=true 인데 candidates=0 인
-- 현재 판정에서, 물리 오버랩 자체가 없는지(고도·트리거 반경 계열)
-- 오버랩은 있는데 등록이 안 되는지(라이더 해석 계열)를 가른다.
function Diagnostics:capsule_overlap_census(actor)
    local census = {
        total = "unavailable",
        interactive = "unavailable",
        first_interactive = "none",
    }
    pcall(function()
        local capsule = unwrap(
            self:get_component(actor, CAPSULE_COMPONENT_CLASS)
        )
        if not self:is_valid(capsule) then
            return
        end
        -- 반환 형태 관용(0.7.4 라이브: 단일 unwrap 은 unavailable 로
        -- 죽었다). out 배열이 첫 반환·둘째 반환·래퍼 어느 형태로 와도
        -- 받는다.
        local returns = table.pack(
            pcall(capsule.GetOverlappingComponents, capsule)
        )
        if returns[1] ~= true then
            return
        end
        local overlaps = nil
        for index = 2, returns.n do
            local candidate = unwrap(returns[index])
            if candidate ~= nil then
                overlaps = candidate
                break
            end
        end
        if overlaps == nil then
            return
        end
        local total = 0
        local interactive = 0
        local first = nil
        local function visit(component)
            component = unwrap(component)
            if component == nil then
                return
            end
            total = total + 1
            local full_name = ""
            pcall(function()
                full_name = tostring(component:GetClass():GetFullName())
            end)
            if full_name:find("Interact", 1, true) ~= nil then
                interactive = interactive + 1
                if first == nil then
                    first = full_name
                end
            end
        end
        local counted = false
        if type(overlaps) == "table"
            and type(overlaps.ForEach) ~= "function"
        then
            for _, component in ipairs(overlaps) do
                visit(component)
            end
            counted = true
        elseif type(overlaps.ForEach) == "function" then
            overlaps:ForEach(function(_, component)
                visit(component)
            end)
            counted = true
        else
            -- TArray 유저데이터: 길이·색인 프로토콜로 순회한다.
            local length_ok, length = pcall(function()
                return #overlaps
            end)
            if length_ok and type(length) == "number" then
                for index = 1, length do
                    pcall(function()
                        visit(overlaps[index])
                    end)
                end
                counted = true
            end
        end
        if not counted then
            return
        end
        census.total = total
        census.interactive = interactive
        census.first_interactive = first or "none"
    end)
    return census
end

-- 월드 차원의 라이더 해석 검증. 네이티브 Ride 는 확정돼 있어도
-- (rider/controller IsRiding=true), 트리거·줍기류가 쓰는 역방향 조회
-- PalUtility.FindRiderByRidingActor(조이) 가 이 탑승을 플레이어로
-- 해석하는지는 별개다. "player" 가 아니면 스톡 세계가 이 기체를 탑승
-- 관계로 인식하지 못하는 것이 실증된다.
function Diagnostics:rider_resolution_probe()
    local resolution = "unavailable"
    pcall(function()
        local utility = self:pal_utility_default()
        if not self:is_valid(utility) or not self:is_valid(self.zoe) then
            return
        end
        local called, value = reflected_call(
            utility,
            "FindRiderByRidingActor",
            self.zoe
        )
        if not called then
            return
        end
        value = unwrap(value)
        if value == nil then
            resolution = "nil"
        elseif self:is_same(value, self.player) then
            resolution = "player"
        else
            resolution = "other"
        end
    end)
    return resolution
end

-- Interaction census work is diagnostic-only. Logger mocks without an
-- is_enabled method retain the historical always-enabled behavior, while the
-- production OFF logger skips it unless explicit runtime metrics are armed.
function Diagnostics:mounted_interact_diagnostics_enabled()
    return log_enabled(self.logger, "INFO")
        or self:mounted_performance_diagnostics_enabled()
end

-- 1 Hz 탑승 인구조사. 기존 프로브 3종을 한 이벤트로 묶는다 - 탭 없이도
-- 후보 0 의 원인 가지(물리 미중첩/등록 차단/재비활성/조이 쪽 수집)가
-- 다음 탑승 로그만으로 갈리게 한다.
function Diagnostics:emit_mounted_interact_census()
    local helicopter = self.root.helicopter
    local component = self.player_interact_component
    local fields = {
        candidates = "unavailable",
        disable_flags = "unavailable",
        dispatch_failures = helicopter.mounted_interact_dispatch_failures or 0,
        dispatches = helicopter.mounted_interact_dispatches or 0,
        flag_clears = helicopter.mounted_interact_flag_clears or 0,
        interact_enabled = "unavailable",
        native_cycles = helicopter.mounted_interact_native_cycles or 0,
        rider_resolution = self:rider_resolution_probe(),
    }
    if self:is_valid(component) then
        local probe = self:mounted_interact_probe(component)
        fields.candidates = probe.candidates
        fields.disable_flags = probe.disable_flags
        fields.interact_enabled = probe.interact_enabled
        fields.player_capsule_profile = probe.player_capsule_profile
        fields.zoe_capsule_profile = probe.zoe_capsule_profile
    end
    -- 탈것(조이) 쪽 컴포넌트가 바닐라 탑승 상호작용의 실제 표면이다.
    fields.zoe_interact_candidates = "absent"
    fields.zoe_interact_enabled = "absent"
    if self:is_valid(self.zoe_interact_component) then
        local zoe_probe = self:mounted_interact_probe(
            self.zoe_interact_component
        )
        fields.zoe_interact_candidates = zoe_probe.candidates
        fields.zoe_interact_enabled = zoe_probe.interact_enabled
    end
    local player_census = self:capsule_overlap_census(self.player)
    fields.player_overlaps = player_census.total
    fields.player_interact_overlaps = player_census.interactive
    fields.player_first_interactive = player_census.first_interactive
    local zoe_census = self:capsule_overlap_census(self.zoe)
    fields.zoe_overlaps = zoe_census.total
    fields.zoe_interact_overlaps = zoe_census.interactive
    fields.zoe_first_interactive = zoe_census.first_interactive
    self.logger:emit("INFO", "helicopter_mounted_interact_census", fields)
end

function Diagnostics:maybe_emit_mounted_interact_census(now)
    if now < (self.next_mounted_interact_census_at or 0.0) then
        return false
    end
    self.next_mounted_interact_census_at = now + 1.0
    if not self:mounted_interact_diagnostics_enabled() then
        return false
    end
    self:emit_mounted_interact_census()
    return true
end

return Diagnostics
