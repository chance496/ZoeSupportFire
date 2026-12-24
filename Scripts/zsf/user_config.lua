-- 사용자 설정 값 엔진(0.9.8): 값의 출처는 Mod Options Framework 메뉴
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

UserConfig.SCHEMA_VERSION = 7

-- 메뉴 표시 순서 = 이 배열 순서. label 은 영문, desc 는 한국어 라벨.
UserConfig.SCHEMA = {
    {
        key = "helicopter_flight_speed",
        i18n = { ja = "ヘリの基本飛行速度", zh = "直升机基础飞行速度", ru = "Базовая скорость полёта вертолёта" },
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
        i18n = { ja = "ヘリの加速（スプリント）速度", zh = "直升机加速（冲刺）速度", ru = "Скорость спринта вертолёта" },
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
        key = "helicopter_zoe_damage_reduction",
        i18n = { ja = "ヘリ搭乗中のゾーイ被ダメージ軽減率", zh = "乘坐直升机时佐伊受到的伤害减免", ru = "Снижение урона Зое в вертолёте" },
        label = "Mounted Zoe Damage Reduction",
        desc = "헬기 탑승 중 조이 받는 피해 감소율",
        kind = "number", default = 0.5, min = 0, max = 1,
        choices = { 0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1 },
    },
    {
        key = "helicopter_player_damage_reduction",
        i18n = { ja = "ヘリ搭乗中のプレイヤー被ダメージ軽減率", zh = "乘坐直升机时玩家受到的伤害减免", ru = "Снижение урона игроку в вертолёте" },
        label = "Mounted Player Damage Reduction",
        desc = "헬기 탑승 중 플레이어 받는 피해 감소율",
        kind = "number", default = 0, min = 0, max = 1,
        choices = { 0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1 },
    },
    {
        key = "rocket_chance",
        i18n = { ja = "機関銃ボーナスロケット確率", zh = "机枪奖励火箭概率", ru = "Шанс бонусной ракеты пулемёта" },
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
        i18n = { ja = "ボーナスロケットのダメージ", zh = "奖励火箭伤害", ru = "Урон бонусной ракеты" },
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
        key = "missile_damage",
        i18n = { ja = "ゾーイのサルボミサイルのダメージ", zh = "佐伊齐射导弹伤害", ru = "Урон ракет залпа Зои" },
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
        i18n = { ja = "サルボ再発射間隔（秒）", zh = "齐射冷却时间（秒）", ru = "Перезарядка залпа (сек)" },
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
        i18n = { ja = "被弾回避（ローリング）確率", zh = "受击闪避（翻滚）概率", ru = "Шанс уклонения (переката)" },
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
        i18n = { ja = "反撃グレネードのダメージ", zh = "反击手雷伤害", ru = "Урон ответной гранаты" },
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
        i18n = { ja = "グレネードの投擲速度", zh = "手雷投掷速度", ru = "Скорость броска гранаты" },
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
        i18n = { ja = "ゾーイのAIボイスのオン/オフ", zh = "佐伊AI语音开关", ru = "Голос Зои (вкл/выкл)" },
        label = "AI Voice",
        alias = "voice",
        default = true,
        kind = "boolean",
        desc = "조이 AI 보이스 on/off",
    },
    {
        -- 모드 음성은 언리얼 기본 오디오로 재생되어 게임(Wwise)의 음량
        -- 설정을 따르지 않는다. 그래서 별도 음량이 필요하다.
        key = "voice_volume",
        i18n = { ja = "ゾーイのAIボイスの音量", zh = "佐伊AI语音音量", ru = "Громкость голоса Зои" },
        label = "AI Voice Volume",
        desc = "조이 AI 보이스 음량",
        kind = "number", default = 1, min = 0, max = 1,
        choices = { 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1 },
    },
}

local function clamp(entry, value)
    if entry.kind == "boolean" then
        if type(value) == "boolean" then
            return value, false
        end
        return entry.default, true
    end
    local number = tonumber(value)
    if number == nil or number ~= number
        or number == math.huge or number == -math.huge
    then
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
        if type(root.voice_director_service) == "table" then
            root.voice_director_service.volume = v.voice_volume
        end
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
            -- Every published setting has a canonical key; command aliases
            -- are optional and must not make a settings sync fail.
            parts[#parts + 1] = entry.key .. "="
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
