package.path = "./?.lua;./?/init.lua;" .. package.path

-- 사용자 설정(0.9.2) 계약: ① 부팅 시 스키마 기본값이 라이브 표면에
-- 적용된다(프레임워크 부재 = 기본값 전용), ② Mod Options 브리지가
-- 스키마(13옵션+섹션3·다국어 라벨)를 등록하고, ③ 등록 콜백·세대
-- sync 가 메뉴 값을 클램프해 라이브 채택한다, ④ 스로틀·세대 추적이
-- 계약(상시 폴링 금지)대로 동작한다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")
local DodgePolicy = require("zsf.combat.dodge_policy")
local DodgeCounter = require("zsf.combat.dodge_counter")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")
local UserConfig = require("zsf.user_config")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local stub_client = {
    registered_schema = nil,
    callback = nil,
    generation_value = 1,
    pending_values = nil,
}
function stub_client.register_when_ready(schema, callback)
    stub_client.registered_schema = schema
    stub_client.callback = callback
end
function stub_client.generation()
    return stub_client.generation_value
end
function stub_client.sync(previous_generation, apply_callback)
    if stub_client.generation_value ~= previous_generation
        and stub_client.pending_values ~= nil
    then
        apply_callback(stub_client.pending_values)
    end
    return stub_client.generation_value
end

local now = 1000
local logs = {}
local api, mock = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    weapon = { generate_immediately = true },
})
local started = Bootstrap.start({
    api = api,
    clock = function() return now end,
    environment = {},
    helicopter_enabled = true,
    sink = function(line) logs[#logs + 1] = line end,
    mod_options_client = stub_client,
    voice_enabled = true,
})
assert_true(started.ok, "runtime starts")
local root = started.value
assert_true(mock ~= nil, "mock runtime present")

-- [1] 부팅 = 스키마 기본값 적용(프레임워크 응답 전).
assert_equal(DodgePolicy.CHANCE, 0.2, "dodge default applies at boot")
assert_equal(DodgeCounter.TUNING.grenade_damage, 120,
    "grenade default applies at boot")
assert_equal(
    TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds, 15,
    "salvo cooldown default applies at boot")
assert_equal(root.features.voice_enabled, true,
    "voice default keeps the boot feature flag")
assert_equal(root.features.helicopter_enabled, true,
    "the build-level helicopter feature flag remains enabled")
assert_equal(root.user_config.values.rocket_chance, 0.10,
    "the existing ten-percent bonus rocket default is preserved")
assert_equal(root.helicopter_service.active, true,
    "the build-level helicopter service starts")

-- [2] 스키마 등록 형태.
local schema = stub_client.registered_schema
assert_true(schema ~= nil, "the bridge must register a schema")
assert_equal(schema.id, "ZoeSupportFire", "schema id")
assert_equal(schema.apply_mode, "event", "schema apply mode")
assert_equal(#schema.options, 16,
    "13 options plus 3 sections must be published")
assert_equal(schema.version, 10,
    "adding the voice volume must raise the settings generation")
assert_equal(root.voice_director_service.volume, 1,
    "voice lines keep their full volume by default")
assert_equal(schema.title, "ZOE Overhaul",
    "the outward-facing brand name must be ZOE Overhaul")
-- 숫자 항목은 전부 enum 프리셋(타이핑 상자 금지 - 백스페이스가 메뉴를
-- 닫는 실측 문제), 기본값은 안정 문자열이어야 한다.
for _, option in ipairs(schema.options) do
    if option.type ~= "section" and option.type ~= "boolean" then
        assert_equal(option.type, "enum",
            "numeric options must be preset dropdowns: " .. option.key)
        assert_true(type(option.default) == "string",
            "enum defaults must be stable strings: " .. option.key)
        assert_true(#option.choices >= 5,
            "presets must give a real spread: " .. option.key)
        local default_listed = false
        for _, choice in ipairs(option.choices) do
            if choice.value == option.default then
                default_listed = true
            end
        end
        assert_true(default_listed,
            "the default must be one of the choices: " .. option.key)
    end
end
local rocket_option = nil
local helicopter_toggle = nil
local helicopter_section_index = nil
local flight_speed_index = nil
for index, option in ipairs(schema.options) do
    if option.key == "rocket_chance" then
        rocket_option = option
    elseif option.key == "helicopter_enabled" then
        helicopter_toggle = option
    elseif option.key == "helicopter_section" then
        helicopter_section_index = index
    elseif option.key == "helicopter_flight_speed" then
        flight_speed_index = index
    end
end
assert_true(rocket_option ~= nil, "bonus rocket chance remains configurable")
assert_true(helicopter_toggle == nil,
    "the full helicopter enable toggle must not be published")
assert_true(helicopter_section_index ~= nil
        and flight_speed_index == helicopter_section_index + 1,
    "the Helicopter section must remain before flight-speed tuning")
assert_equal(rocket_option.default, "0.1",
    "the displayed bonus rocket default remains ten percent")
for _, choice in ipairs(rocket_option.choices) do
    assert_true(tonumber(choice.value) <= 0.9,
        "the existing bonus rocket preset range is preserved")
end

-- [3] 등록 완료 콜백 -> 채택(enum 문자열·클램프 포함).
stub_client.callback({
    dodge_chance = "0.5",
    helicopter_enabled = false,
    machinegun_damage = "80",
    missile_damage = 2000,
    helicopter_flight_speed = 99999,
    voice_volume = "0.3",
})
assert_true(root.mod_options_bridge.active == true,
    "successful registration must activate the bridge")
assert_equal(DodgePolicy.CHANCE, 0.5,
    "menu-delivered enum strings must apply live as numbers")
assert_equal(root.missile_salvo_service.missile_damage, 2000,
    "menu-delivered missile damage must reach the salvo override")
assert_equal(root.voice_director_service.volume, 0.3,
    "the menu volume must reach the voice playback service")
local volume_option = schema.options[#schema.options]
assert_equal(volume_option.key, "voice_volume",
    "the volume follows the voice switch in the Voice section")
assert_equal(volume_option.choices[3].label, "30%",
    "the volume is shown as a percentage")
assert_equal(root.user_config.values.helicopter_flight_speed, 10000,
    "over-range menu values must clamp to the schema maximum")
assert_equal(root.user_config.values.helicopter_enabled, nil,
    "a persisted retired helicopter toggle must be ignored")
assert_equal(root.helicopter_service.active, true,
    "a retired false toggle must not stop the helicopter service")
local minigun_option = nil
for _, option in ipairs(schema.options) do
    if option.key == "machinegun_damage" then
        minigun_option = option
    end
end
assert_true(minigun_option == nil,
    "the ineffective minigun damage option must not be published")
assert_true(root.user_config.values.machinegun_damage == nil,
    "a persisted legacy minigun value must be ignored")
assert_equal(#UserConfig.SCHEMA, 13,
    "the production value schema contains only published settings")
for _, entry in ipairs(UserConfig.SCHEMA) do
    assert_true(entry.feature == nil,
        "the production value schema has no hidden feature settings")
end

-- [4] Apply 세대 증가 -> sync 채택 + 세대 추적 + 스로틀.
now = now + 5
stub_client.generation_value = 2
stub_client.pending_values = { dodge_chance = "0.7" }
assert_true(root.mod_options_bridge:sync() == true,
    "a new generation must be adopted by sync")
assert_equal(DodgePolicy.CHANCE, 0.7, "synced values must apply live")
assert_equal(root.mod_options_bridge.generation, 2,
    "the bridge must track the applied generation")
assert_true(root.mod_options_bridge:sync() == false,
    "an immediate second sync must be throttled")
now = now + 5
assert_true(root.mod_options_bridge:sync() == false,
    "an unchanged generation must adopt nothing")

-- [5] 라벨 계약(0.9.7): 기본 라벨=영어, ko/ja/zh-Hans/ru 맵 동봉
-- (프레임워크 감지 버그 수정 시 자동 활성).
for _, option in ipairs(schema.options) do
    local labels = option.labels or {}
    for _, locale in ipairs({ "ko", "ja", "zh-Hans", "ru" }) do
        assert_true(type(labels[locale]) == "string" and #labels[locale] > 0,
            "missing " .. locale .. " label: " .. option.key)
    end
end

-- Non-finite settings must never reach reflected movement/damage setters.
for _, invalid in ipairs({ 0 / 0, math.huge, -math.huge, '1e9999' }) do
    for _, entry in ipairs(UserConfig.SCHEMA) do
        if entry.kind ~= 'boolean' then
            root.user_config:adopt_values({ [entry.key] = invalid })
            assert_equal(root.user_config.values[entry.key], entry.default,
                'non-finite setting must use default: ' .. entry.key)
        end
    end
end

-- Non-default mounted damage settings have no optional command aliases.
-- Summaries must still be safe both directly and during the production WARN
-- sync path: Lua constructs INFO fields before the logger can filter them.
local summary_failures = {}
local function check_summary_regression(name, callback)
    local ok, message = pcall(callback)
    if not ok then
        summary_failures[#summary_failures + 1] = name .. ": " .. tostring(message)
    end
end

check_summary_regression("zoe_damage_summary", function()
    local config = UserConfig.new({ features = {} }, root.logger)
    assert_equal(config:changed_summary(), "defaults", "default summary")
    config:adopt_values({ helicopter_zoe_damage_reduction = "0.8" })
    assert_equal(config:changed_summary(),
        "helicopter_zoe_damage_reduction=0.8",
        "Zoe damage summary uses the published setting key")
end)

check_summary_regression("player_damage_summary", function()
    local config = UserConfig.new({ features = {} }, root.logger)
    config:adopt_values({ helicopter_player_damage_reduction = "0.4" })
    assert_equal(config:changed_summary(),
        "helicopter_player_damage_reduction=0.4",
        "player damage summary uses the published setting key")
end)

check_summary_regression("warn_level_generation_sync", function()
    local logger = root.mod_options_bridge.logger
    local previous_level = logger.minimum_level
    logger.minimum_level = "WARN"
    local ok, message = pcall(function()
        assert_equal(logger:is_enabled("INFO"), false,
            "production WARN logging filters INFO")
        now = now + 5
        stub_client.generation_value = 3
        stub_client.pending_values = {
            helicopter_zoe_damage_reduction = "0.8",
            helicopter_player_damage_reduction = "0.4",
            helicopter_flight_speed = "3000",
        }
        local changed = root.mod_options_bridge:sync()
        assert_equal(changed, true, "non-default damage settings synchronize")
        assert_equal(root.mod_options_bridge.generation, 3,
            "the applied settings generation is retained")
        assert_equal(root.user_config.values.helicopter_zoe_damage_reduction,
            0.8, "Zoe damage setting is preserved")
        assert_equal(root.user_config.values.helicopter_player_damage_reduction,
            0.4, "player damage setting is preserved")
        assert_equal(root.user_config:changed_summary(),
            "helicopter_flight_speed=3000"
                .. " helicopter_zoe_damage_reduction=0.8"
                .. " helicopter_player_damage_reduction=0.4",
            "mixed settings use stable canonical keys")
        assert_equal(root.mod_options_bridge:sync(), false,
            "damage settings keep the existing synchronization throttle")
        now = now + 5
        stub_client.generation_value = 4
        stub_client.pending_values = { helicopter_player_damage_reduction = "0" }
        assert_equal(root.mod_options_bridge:sync(), true,
            "the following runtime event can apply another generation")
        assert_equal(root.user_config.values.helicopter_player_damage_reduction,
            0, "returning a damage setting to its default remains supported")
    end)
    logger.minimum_level = previous_level
    if not ok then error(message) end
end)

if #summary_failures > 0 then
    error("USER_CONFIG_SUMMARY_REGRESSIONS failed=" .. #summary_failures
        .. "/3\n" .. table.concat(summary_failures, "\n"))
end

-- SDK readiness callbacks from a stopped runtime must not alter shared tuning.
root.active = false
DodgePolicy.CHANCE = 0.3
stub_client.callback({ dodge_chance = '0.9' })
assert_equal(DodgePolicy.CHANCE, 0.3, 'late old-runtime registration applied settings')
now = now + 5
stub_client.generation_value = 3
stub_client.pending_values = { dodge_chance = '0.7' }
assert_equal(root.mod_options_bridge:sync(), false, 'stopped bridge synchronized')
assert_equal(DodgePolicy.CHANCE, 0.3, 'stopped bridge changed shared tuning')

-- 전역 오염 정리(다른 테스트 보호).
DodgePolicy.CHANCE = 0.2
DodgeCounter.TUNING.grenade_damage = 120
DodgeCounter.TUNING.grenade_speed = 1800.0
TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds = 15

print("P2_USER_CONFIG_TEST PASS"
    .. " defaults=true schema=true adopt_clamp=true generation_sync=true"
    .. " damage_summary=true warn_sync=true")
