package.path = "./?.lua;./?/init.lua;" .. package.path

-- 사용자 설정(0.9.2) 계약: ① 부팅 시 스키마 기본값이 라이브 표면에
-- 적용된다(프레임워크 부재 = 기본값 전용), ② Mod Options 브리지가
-- 스키마(11옵션+섹션3·한국어 라벨)를 등록하고, ③ 등록 콜백·세대
-- sync 가 메뉴 값을 클램프해 라이브 채택한다, ④ 스로틀·세대 추적이
-- 계약(상시 폴링 금지)대로 동작한다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")
local DodgePolicy = require("zsf.combat.dodge_policy")
local DodgeCounter = require("zsf.combat.dodge_counter")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")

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

-- [2] 스키마 등록 형태.
local schema = stub_client.registered_schema
assert_true(schema ~= nil, "the bridge must register a schema")
assert_equal(schema.id, "ZoeSupportFire", "schema id")
assert_equal(schema.apply_mode, "event", "schema apply mode")
assert_equal(#schema.options, 14,
    "11 options plus 3 sections must be published")
assert_true(schema.titles ~= nil and schema.titles.ko ~= nil,
    "the schema must carry the Korean title")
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

-- [3] 등록 완료 콜백 -> 채택(enum 문자열·클램프 포함).
stub_client.callback({
    dodge_chance = "0.5",
    missile_damage = 2000,
    helicopter_flight_speed = 99999,
})
assert_true(root.mod_options_bridge.active == true,
    "successful registration must activate the bridge")
assert_equal(DodgePolicy.CHANCE, 0.5,
    "menu-delivered enum strings must apply live as numbers")
assert_equal(root.missile_salvo_service.missile_damage_override, 2000,
    "menu-delivered missile damage must reach the salvo override")
assert_equal(root.user_config.values.helicopter_flight_speed, 10000,
    "over-range menu values must clamp to the schema maximum")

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

-- [5] 스키마 로컬라이제이션: 모든 항목·섹션이 ko/ja/zh-Hans/ru 라벨을
-- 가진다(en 은 기본 label).
for _, option in ipairs(schema.options) do
    local labels = option.labels or {}
    for _, locale in ipairs({ "ko", "ja", "zh-Hans", "ru" }) do
        assert_true(type(labels[locale]) == "string"
                and #labels[locale] > 0,
            "missing " .. locale .. " label: " .. option.key)
    end
end
assert_true(schema.titles.ja ~= nil and schema.titles["zh-Hans"] ~= nil
        and schema.titles.ru ~= nil,
    "the schema title must be localized for ja/zh-Hans/ru")

-- [6] 능동 수집 진공: 구체 오버랩 목록 기반(전역 스캔 금지 - 부하
-- 유계), 드롭 모델만, bAutoPickedUp 은 건너뛴다.
local heli = root.helicopter_service
local function fake_class(name)
    return { GetFullName = function() return name end }
end
local function fake_drop(id, model_class, picked)
    local model = {
        bAutoPickedUp = picked == true,
        requested = false,
        class = fake_class(model_class),
    }
    function model:IsValid() return true end
    function model:GetAddress() return id end
    function model:GetClass() return self.class end
    function model:RequestPickup(auto)
        self.requested = true
        self.requested_auto = auto
    end
    local drop = { model = model }
    function drop:IsValid() return true end
    function drop:GetAddress() return id + 1 end
    function drop:GetModel() return self.model end
    return drop
end
local near = fake_drop(9100,
    "Class /Script/Pal.PalMapObjectDropItemModel", false)
local other = fake_drop(9200,
    "Class /Script/Pal.PalMapObjectConvertItemModel", false)
local taken = fake_drop(9300,
    "Class /Script/Pal.PalMapObjectDropItemModel", true)
local no_model = {}
function no_model:IsValid() return true end
function no_model:GetAddress() return 9400 end
local fake_sphere = {}
function fake_sphere:IsValid() return true end
function fake_sphere:GetAddress() return 9500 end
function fake_sphere:GetOverlappingActors()
    return { near, other, taken, no_model }
end
heli.ride_pickup_sphere = fake_sphere
assert_equal(heli:vacuum_nearby_drop_items(), 1,
    "only unclaimed drop-item models in the overlap set are vacuumed")
assert_true(near.model.requested == true
        and near.model.requested_auto == true,
    "the vacuum must call RequestPickup(bByAutoPickup=true)")
assert_true(other.model.requested == false,
    "non-drop map objects must be untouched")
assert_true(taken.model.requested == false,
    "already picked-up models must be skipped")
heli.ride_pickup_sphere = nil

-- 전역 오염 정리(다른 테스트 보호).
DodgePolicy.CHANCE = 0.2
DodgeCounter.TUNING.grenade_damage = 120
DodgeCounter.TUNING.grenade_speed = 1800.0
TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds = 15

print("P2_USER_CONFIG_TEST PASS"
    .. " defaults=true schema=true adopt_clamp=true generation_sync=true")
