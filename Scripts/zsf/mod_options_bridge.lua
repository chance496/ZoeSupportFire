-- Mod Options Framework 연동(0.9.2): 창작마당 모드 PalModOptions
-- (3771664251, MIT)가 설치돼 있으면 ESC -> Mod Options 에 조이 설정
-- 페이지를 등록한다. 선택적 연동 - 프레임워크 부재·등록 실패 시에는
-- 스키마 기본값으로만 동작한다(사용자 지정). SDK 계약(v1)대로 상시
-- 폴링 없이 기존 이벤트(근접 감시 사슬)에서 세대 비교 동기화만 한다.
-- SDK 파일(PalModOptionsClient.lua/pmo_json.lua)은 배포 문서의 지시대로
-- Scripts 루트에 동봉한다.
local Result = require("zsf.result")
local UserConfig = require("zsf.user_config")

local ModOptionsBridge = {}
ModOptionsBridge.__index = ModOptionsBridge

-- 세대 비교는 공유 변수 1회 판독이지만, 150ms 사슬에서 매 틱 돌 필요는
-- 없다 - 1초 간격이면 메뉴 Apply 체감 즉시다.
ModOptionsBridge.SYNC_MIN_INTERVAL_SECONDS = 1.0

ModOptionsBridge.SECTION_LABELS = {
    helicopter = {
        en = "Helicopter",
        ko = "헬리콥터",
        ja = "ヘリコプター",
        zh = "直升机",
        ru = "Вертолёт",
    },
    combat = {
        en = "Combat",
        ko = "전투",
        ja = "戦闘",
        zh = "战斗",
        ru = "Бой",
    },
    voice = {
        en = "Voice",
        ko = "보이스",
        ja = "ボイス",
        zh = "语音",
        ru = "Голос",
    },
}

-- 기본 라벨은 영어이며 ko/ja/zh-Hans/ru 라벨은 프레임워크가 선택한다.
-- PalModOptions v0.1.16 은 언어 감지를 수정했고 기존 v1 SDK 계약을
-- 유지하므로 같은 로케일 맵으로 현재 게임 언어를 표시한다.
local function locale_labels(ko, ja, zh, ru)
    return {
        ko = ko,
        ja = ja,
        ["zh-Hans"] = zh,
        ru = ru,
    }
end

ModOptionsBridge.SECTION_OF_KEY = {
    helicopter_flight_speed = "helicopter",
    rocket_chance = "combat",
    voice_enabled = "voice",
}

function ModOptionsBridge.new(root, logger, user_config, options)
    local opts = type(options) == "table" and options or {}
    return setmetatable({
        root = root,
        logger = logger,
        user_config = user_config,
        client = opts.client,
        clock = opts.clock or os.clock,
        active = false,
        generation = 0,
        last_sync_clock = nil,
        sync_applied_count = 0,
    }, ModOptionsBridge)
end

-- 확률류는 % 표기가 읽기 좋다.
local PERCENT_KEYS = {
    helicopter_zoe_damage_reduction = true,
    helicopter_player_damage_reduction = true,
    rocket_chance = true,
    dodge_chance = true,
    voice_volume = true,
}

local function choice_number_text(value)
    return string.format("%.6g", value)
end

local function choice_label(entry, value)
    local text
    if PERCENT_KEYS[entry.key] then
        text = string.format("%.6g%%", value * 100)
    else
        text = choice_number_text(value)
    end
    if value == entry.default then
        text = text .. " *"
    end
    return text
end

function ModOptionsBridge:build_schema()
    local options = {}
    for _, entry in ipairs(UserConfig.SCHEMA) do
        local feature_enabled = entry.feature == nil
            or (self.root.features ~= nil
                and self.root.features[entry.feature] == true)
        if feature_enabled then
            local section = ModOptionsBridge.SECTION_OF_KEY[entry.key]
            if section ~= nil then
                local labels = ModOptionsBridge.SECTION_LABELS[section]
                options[#options + 1] = {
                    key = section .. "_section",
                    type = "section",
                    label = labels.en,
                    labels = locale_labels(
                        labels.ko, labels.ja, labels.zh, labels.ru),
                }
            end
            local i18n = entry.i18n or {}
            local option = {
                key = entry.key,
                label = entry.label,
                labels = locale_labels(
                    entry.desc, i18n.ja, i18n.zh, i18n.ru),
            }
            if entry.kind == "boolean" then
                option.type = "boolean"
                option.default = entry.default
            elseif entry.choices ~= nil then
                -- 숫자 입력 상자는 타이핑이 필요하고 백스페이스가 메뉴를
                -- 닫는 문제가 있다(사용자 실측) - 프리셋 드롭다운(enum,
                -- 클릭 선택)으로 대체한다. enum 값은 안정 문자열 계약이라
                -- 십진 표기를 그대로 쓴다. '*' = 기본값.
                option.type = "enum"
                option.default = choice_number_text(entry.default)
                local choices = {}
                for _, value in ipairs(entry.choices) do
                    choices[#choices + 1] = {
                        value = choice_number_text(value),
                        label = choice_label(entry, value),
                    }
                end
                option.choices = choices
            else
                option.type = entry.kind == "integer" and "integer" or "number"
                option.default = entry.default
                option.minimum = entry.min
                option.maximum = entry.max
            end
            options[#options + 1] = option
        end
    end
    return {
        api = 1,
        id = "ZoeSupportFire",
        mod_folder = "ZoeSupportFire",
        title = "ZOE Overhaul",
        description = "Zoe companion tuning: helicopter, salvo, dodge,"
            .. " grenade, voice.",
        descriptions = {
            ko = "조이 강화 설정: 헬기·살보·회피·수류탄·보이스.",
            ja = "ゾーイ強化MODの設定：ヘリ・サルボ・回避・グレネード・ボイス。",
            ["zh-Hans"] = "佐伊强化模组设置：直升机·齐射·闪避·手雷·语音。",
            ru = "Настройки мода Зои: вертолёт, залп,"
                .. " уклонение, граната, голос.",
        },
        -- v10: 보이스 음량 추가. 기존 저장값은 그대로 유지되고, 설정
        -- 파일의 미등록 키는 프레임워크가 무시한다.
        version = 10,
        apply_mode = "event",
        options = options,
    }
end

-- 메뉴 값 -> 값 엔진(user_config) 채택: 클램프 + 라이브 적용.
function ModOptionsBridge:adopt(values)
    if type(values) ~= "table" then
        return false
    end
    return self.user_config:adopt_values(values)
end

function ModOptionsBridge:on_registered(settings, registration_error)
    -- A bounded SDK startup retry may complete after this runtime is gone.
    -- Shared tuning modules can already belong to its replacement then.
    if self.root.active ~= true then return end
    if settings == nil then
        self.logger:emit("INFO", "mod_options_unavailable", {
            reason = tostring(registration_error),
        })
        return
    end
    self.active = true
    pcall(function()
        self.generation = tonumber(self.client.generation()) or 0
    end)
    self:adopt(settings)
    self.logger:emit("INFO", "mod_options_registered", {
        generation = self.generation,
        page = "ESC > Mod Options > ZOE Overhaul",
    })
end

function ModOptionsBridge:start()
    if self.client == nil then
        local ok, client = pcall(require, "PalModOptionsClient")
        if not ok or type(client) ~= "table"
            or type(client.register_when_ready) ~= "function"
        then
            self.logger:emit("INFO", "mod_options_sdk_unavailable", {})
            return Result.ok(false, "mod_options_sdk_unavailable",
                "mod_options_start")
        end
        self.client = client
    end
    local schema = self:build_schema()
    local registered, register_error = pcall(function()
        self.client.register_when_ready(
            schema,
            function(settings, registration_error)
                pcall(function()
                    self:on_registered(settings, registration_error)
                end)
            end
        )
    end)
    if not registered then
        self.logger:emit("WARN", "mod_options_register_failed", {
            message = tostring(register_error),
        })
        return Result.ok(false, "mod_options_register_failed",
            "mod_options_start")
    end
    return Result.ok(true, "mod_options_registering", "mod_options_start")
end

-- 기존 이벤트에서 호출되는 세대 동기화(계약 5절). 스로틀 1초.
function ModOptionsBridge:sync()
    if self.root.active ~= true or self.active ~= true or self.client == nil then
        return false
    end
    local now = nil
    pcall(function() now = self.clock() end)
    if type(now) == "number" and self.last_sync_clock ~= nil
        and now - self.last_sync_clock
            < ModOptionsBridge.SYNC_MIN_INTERVAL_SECONDS
    then
        return false
    end
    self.last_sync_clock = now
    local changed = false
    pcall(function()
        local next_generation = self.client.sync(
            self.generation,
            function(values)
                changed = self:adopt(values) or changed
            end
        )
        if tonumber(next_generation) ~= nil then
            self.generation = tonumber(next_generation)
        end
    end)
    if changed then
        self.sync_applied_count = self.sync_applied_count + 1
        self.logger:emit("INFO", "mod_options_applied", {
            generation = self.generation,
            summary = self.user_config:changed_summary(),
        })
    end
    return changed
end

return ModOptionsBridge
