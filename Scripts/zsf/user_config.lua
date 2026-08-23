-- 사용자 설정 값 엔진(0.9.2): 값의 출처는 Mod Options Framework 메뉴
-- 하나다(사용자 지정 - 0.9.0 의 채팅 명령·Saved 설정 파일 표면은
-- 은퇴). 프레임워크가 없으면 아래 스키마 기본값으로만 동작한다.
-- 적용은 전부 라이브 표면(매 사용 시 재판독되는 모듈 테이블·서비스
-- 필드)에 쓴다 - 틱·폴링 없음. 값 저장·복원은 프레임워크가 소유한다
-- (PalModOptions 쪽 ini; 우리 스키마 default 가 Restore Defaults 의
-- 기준값이 된다).
local Result = require("zsf.result")
local DodgePolicy = require("zsf.combat.dodge_policy")
local DodgeCounter = require("zsf.combat.dodge_counter")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")

local UserConfig = {}
UserConfig.__index = UserConfig

UserConfig.SCHEMA_VERSION = 1

-- 메뉴 표시 순서 = 이 배열 순서. label 은 영문, desc 는 한국어 라벨.
UserConfig.SCHEMA = {
    {
        key = "helicopter_flight_speed",
        choices = { 1000, 1500, 2000, 2500, 3000, 4000, 5000, 7000, 10000 },
        label = "Helicopter Flight Speed",
        alias = "speed",
        default = 2000.0,
        min = 600,
        max = 10000,
        kind = "number",
        desc = "헬기 기본 비행 속도",
    },
    {
        key = "helicopter_sprint_speed",
        choices = { 1500, 2000, 2500, 3000, 4000, 5000, 7000, 12000 },
        label = "Helicopter Sprint Speed",
        alias = "sprint",
        default = 2500.0,
        min = 600,
        max = 12000,
        kind = "number",
        desc = "헬기 가속(스프린트) 속도",
    },
    {
        key = "rocket_chance",
        choices = { 0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.5, 0.7, 0.9 },
        label = "Bonus Rocket Chance",
        alias = "rocket",
        default = 0.10,
        min = 0.0,
        max = 0.9,
        kind = "number",
        desc = "기관총 보너스 로켓 확률 (0~0.9)",
    },
    {
        key = "rocket_damage",
        choices = { 400, 800, 1200, 1600, 2400, 3200, 4800, 6400, 10000 },
        label = "Bonus Rocket Damage",
        alias = "rocketdmg",
        default = 1600,
        min = 1,
        max = 100000,
        kind = "integer",
        desc = "보너스 로켓 피해량",
    },
    {
        key = "pickup_radius",
        choices = { 0, 2500, 5000, 8000, 12000, 20000 },
        label = "Mounted Pickup Radius (cm)",
        alias = "pickup",
        default = 5000.0,
        min = 0,
        max = 20000,
        kind = "number",
        desc = "탑승 중 아이템 수집 반경(cm)",
    },
    {
        key = "missile_damage",
        choices = { 400, 800, 1200, 1600, 2400, 3200, 4800, 6400, 10000 },
        label = "Salvo Missile Damage",
        alias = "missile",
        default = 1600,
        min = 1,
        max = 100000,
        kind = "integer",
        desc = "조이 살보 미사일 피해량",
    },
    {
        key = "salvo_cooldown_seconds",
        choices = { 5, 10, 15, 20, 30, 45, 60, 120 },
        label = "Salvo Cooldown (seconds)",
        alias = "cooldown",
        default = 15,
        min = 5,
        max = 600,
        kind = "number",
        desc = "살보 재발사 주기(초)",
    },
    {
        key = "dodge_chance",
        choices = { 0, 0.1, 0.2, 0.3, 0.5, 0.7, 0.95 },
        label = "Dodge Chance",
        alias = "dodge",
        default = 0.2,
        min = 0.0,
        max = 0.95,
        kind = "number",
        desc = "피격 회피(구르기) 확률",
    },
    {
        key = "grenade_damage",
        choices = { 0, 60, 120, 240, 480, 960, 2000 },
        label = "Counter Grenade Damage",
        alias = "grenadedmg",
        default = 120,
        min = 0,
        max = 100000,
        kind = "integer",
        desc = "반격 수류탄 피해량",
    },
    {
        key = "grenade_speed",
        choices = { 1200, 1500, 1800, 2400, 3000, 6000 },
        label = "Grenade Throw Speed",
        alias = "grenadespeed",
        default = 1800.0,
        min = 600,
        max = 6000,
        kind = "number",
        desc = "수류탄 투척 속도",
    },
    {
        key = "voice_enabled",
        label = "AI Voice",
        alias = "voice",
        default = true,
        kind = "boolean",
        desc = "조이 AI 보이스 on/off",
    },
}

function UserConfig.schema_entry(name)
    if type(name) ~= "string" then
        return nil
    end
    local lowered = name:lower()
    for _, entry in ipairs(UserConfig.SCHEMA) do
        if entry.key == lowered or entry.alias == lowered then
            return entry
        end
    end
    return nil
end

local function clamp(entry, value)
    if entry.kind == "boolean" then
        if type(value) == "boolean" then
            return value, false
        end
        return entry.default, true
    end
    local number = tonumber(value)
    if number == nil then
        return entry.default, true
    end
    local clamped = number
    if entry.min ~= nil and clamped < entry.min then
        clamped = entry.min
    end
    if entry.max ~= nil and clamped > entry.max then
        clamped = entry.max
    end
    if entry.kind == "integer" then
        clamped = math.floor(clamped + 0.5)
    end
    return clamped, clamped ~= number
end

local function default_values()
    local values = {}
    for _, entry in ipairs(UserConfig.SCHEMA) do
        values[entry.key] = entry.default
    end
    return values
end

function UserConfig.new(root, logger)
    return setmetatable({
        root = root,
        logger = logger,
        values = default_values(),
    }, UserConfig)
end

local function serialize_value(entry, value)
    if entry.kind == "boolean" then
        return value and "true" or "false"
    end
    if entry.kind == "integer" then
        return string.format("%d", math.floor(value + 0.5))
    end
    return string.format("%.6g", value)
end

-- 값 라우팅. 전 표면이 라이브(매 사용 시 재판독) 또는 서비스가 즉시
-- 재적용을 수행한다. 실패는 개별 pcall 로 고립 - 한 표면의 문제가
-- 나머지 적용을 막지 않는다.
function UserConfig:apply()
    local v = self.values
    local root = self.root
    pcall(function()
        DodgePolicy.CHANCE = v.dodge_chance
    end)
    pcall(function()
        DodgeCounter.TUNING.grenade_damage = v.grenade_damage
        DodgeCounter.TUNING.grenade_speed = v.grenade_speed
    end)
    pcall(function()
        TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds =
            v.salvo_cooldown_seconds
    end)
    pcall(function()
        -- 부팅 기능 플래그(main.lua voice_enabled)가 켠 경우에만 사용자
        -- 토글이 의미를 갖는다 - 기능이 꺼진 빌드/테스트를 침범하지
        -- 않는다.
        if self.voice_feature_base == nil then
            self.voice_feature_base = root.features.voice_enabled == true
        end
        root.features.voice_enabled =
            self.voice_feature_base and v.voice_enabled == true
    end)
    pcall(function()
        if type(root.missile_salvo_service) == "table" then
            root.missile_salvo_service:set_missile_damage(v.missile_damage)
        end
    end)
    pcall(function()
        if type(root.helicopter_service) == "table" then
            root.helicopter_service:apply_user_tuning({
                flight_speed = v.helicopter_flight_speed,
                sprint_speed = v.helicopter_sprint_speed,
                rocket_chance = v.rocket_chance,
                rocket_damage = v.rocket_damage,
                pickup_radius = v.pickup_radius,
            })
        end
    end)
    return Result.ok(true, "config_applied", "user_config_apply")
end

-- Mod Options 메뉴 채택 경로: 메뉴가 넘긴 값 묶음을 클램프해 일괄
-- 채택하고 적용한다.
function UserConfig:adopt_values(map)
    if type(map) ~= "table" then
        return false
    end
    local changed = false
    for _, entry in ipairs(UserConfig.SCHEMA) do
        local raw = map[entry.key]
        if raw ~= nil then
            local value = select(1, clamp(entry, raw))
            if self.values[entry.key] ~= value then
                self.values[entry.key] = value
                changed = true
            end
        end
    end
    self:apply()
    return changed
end

function UserConfig:changed_summary()
    local parts = {}
    for _, entry in ipairs(UserConfig.SCHEMA) do
        local value = self.values[entry.key]
        if value ~= entry.default then
            parts[#parts + 1] = entry.alias .. "="
                .. serialize_value(entry, value)
        end
    end
    if #parts == 0 then
        return "defaults"
    end
    return table.concat(parts, " ")
end

-- 부팅 진입점: 기본값 적용. 프레임워크가 있으면 브리지가 저장값을
-- 곧 채택한다.
function UserConfig:start()
    self.values = default_values()
    self:apply()
    return Result.ok(true, "user_config_started", "user_config_start")
end

return UserConfig
