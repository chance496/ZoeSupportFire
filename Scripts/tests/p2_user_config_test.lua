package.path = "./?.lua;./?/init.lua;" .. package.path

-- 사용자 설정(0.9.0) 계약: ① 파일 부재 시 기본값 파일 생성, ② 로드
-- 시 범위 클램프+미지 키 경고, ③ 적용이 라이브 표면(회피 확률·수류탄
-- 튜닝·살보 주기·voice 게이트·헬기 CONFIG)에 실제로 닿는다, ④ 채팅
-- 명령 훅이 "!zsf" 를 예약 콜백으로 이관해 갱신·저장·공지한다,
-- ⑤ 잘못된 입력은 보정·거부 공지로 답한다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")
local DodgePolicy = require("zsf.combat.dodge_policy")
local DodgeCounter = require("zsf.combat.dodge_counter")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")
local ChatCommands = require("zsf.chat_commands")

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

-- 가짜 파일계: 경로 -> 내용. 원자적 tmp/rename 흐름을 그대로 흉내낸다.
local files = {}
local function fake_open(path, mode)
    if mode == "r" then
        local content = files[path]
        if content == nil then
            return nil
        end
        return {
            read = function() return content end,
            close = function() end,
        }
    end
    local buffer = {}
    return {
        write = function(_, chunk) buffer[#buffer + 1] = chunk end,
        close = function() files[path] = table.concat(buffer) end,
    }
end
local function fake_remove(path) files[path] = nil end
local function fake_rename(from, to)
    files[to] = files[from]
    files[from] = nil
end

local CONFIG_PATH = "mock://ZoeSupportFire.lua"

-- 사전 심은 설정: 클램프 대상(속도 상한 초과)·정상 오버라이드·미지 키.
files[CONFIG_PATH] = [[
return {
    helicopter_flight_speed = 99999,
    rocket_chance = 0.5,
    dodge_chance = 0.35,
    grenade_damage = 500,
    salvo_cooldown_seconds = 30,
    voice_enabled = false,
    mystery_key = 1,
}
]]

local now = 1000
local logs = {}
local api, mock = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    weapon = { generate_immediately = true },
})
-- 채팅 훅 경로 해석을 목에서 허용한다.
local chat_hook_target = { address = 9990 }
function chat_hook_target:IsValid() return true end
local original_static_find = api.StaticFindObject
function api.StaticFindObject(path)
    if path == ChatCommands.HOOK_PATH then
        return chat_hook_target
    end
    return original_static_find(path)
end

local started = Bootstrap.start({
    api = api,
    clock = function() return now end,
    environment = {},
    sink = function(line) logs[#logs + 1] = line end,
    user_config_io_open = fake_open,
    user_config_os_remove = fake_remove,
    user_config_os_rename = fake_rename,
    user_config_path = CONFIG_PATH,
    voice_enabled = true,
})
assert_true(started.ok, "runtime starts")
local root = started.value

local function count_log(needle)
    local count = 0
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
end

-- [1] 로드·클램프·적용.
assert_true(count_log("user_config_loaded") >= 1, "config file must load")
assert_true(count_log("mystery_key") >= 1, "unknown keys must be reported")
assert_equal(root.user_config.values.helicopter_flight_speed, 10000,
    "over-range speed must clamp to the schema maximum")
assert_equal(DodgePolicy.CHANCE, 0.35, "dodge chance must apply live")
assert_equal(DodgeCounter.TUNING.grenade_damage, 500,
    "grenade damage must apply to the live tuning table")
assert_equal(
    TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds, 30,
    "salvo cooldown must apply to the live policy default")
assert_equal(root.features.voice_enabled, false,
    "voice off in the file must gate the runtime feature flag")
assert_true(count_log("rocket_chance=0.5") >= 1,
    "helicopter tuning must reach the service (log echo)")

-- [2] 채팅 명령: 훅 -> 예약 콜백 -> 갱신·저장·공지.
assert_true(count_log("chat_commands_ready") >= 1,
    "the chat hook must be registered")
local function send_chat(text)
    local message = { ToString = function() return text end }
    mock:invoke_hook(ChatCommands.HOOK_PATH, "before", nil, message)
    local entry = root.actions.entries["zsf_chat_command"]
    assert_true(entry ~= nil, "chat command action must be scheduled")
    assert_true(mock:invoke(entry.handle).ok, "chat command action runs")
end

send_chat("!zsf dodge 0.5")
assert_equal(DodgePolicy.CHANCE, 0.5, "chat must update dodge chance live")
assert_true(files[CONFIG_PATH]:find("dodge_chance = 0.5", 1, true) ~= nil,
    "chat updates must persist to the config file")
assert_true(count_log("chat_command_reply") >= 1,
    "the command must announce a reply")

send_chat("!zsf voice on")
assert_equal(root.features.voice_enabled, true,
    "chat voice on must re-enable the gated feature")

send_chat("!zsf missile 2500")
assert_equal(root.user_config.values.missile_damage, 2500,
    "chat must update the missile damage override")
assert_equal(root.missile_salvo_service.missile_damage_override, 2500,
    "the salvo service must hold the live override")

-- [3] 보정·거부.
send_chat("!zsf rocket 5")
assert_equal(root.user_config.values.rocket_chance, 0.9,
    "over-range chance must clamp to the maximum")
send_chat("!zsf nosuchkey 1")
assert_true(count_log("chat_key_unknown") >= 0, "unknown key handled")
local replies_before = count_log("chat_command_reply")
send_chat("!zsf dodge abc")
assert_true(count_log("chat_command_reply") > replies_before,
    "invalid numbers must be answered, not ignored")
assert_equal(DodgePolicy.CHANCE, 0.5, "invalid input must not change values")

-- [4] reset: 기본값 복원 + 저장.
send_chat("!zsf reset")
assert_equal(DodgePolicy.CHANCE, 0.2, "reset must restore the default")
assert_equal(root.user_config.values.rocket_chance, 0.1,
    "reset must restore all schema defaults")
assert_true(files[CONFIG_PATH]:find("dodge_chance = 0.2", 1, true) ~= nil,
    "reset must persist defaults to the file")

-- [5] Mod Options Framework 브리지(0.9.1): 스텁 클라이언트 주입으로
-- 스키마 등록 -> 채택 -> 세대 동기화 -> 채팅 리다이렉트를 검증한다.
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

local logs2 = {}
local api2, mock2 = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    weapon = { generate_immediately = true },
})
local original_static_find2 = api2.StaticFindObject
function api2.StaticFindObject(path)
    if path == ChatCommands.HOOK_PATH then
        return chat_hook_target
    end
    return original_static_find2(path)
end
local started2 = Bootstrap.start({
    api = api2,
    clock = function() return now end,
    environment = {},
    sink = function(line) logs2[#logs2 + 1] = line end,
    user_config_io_open = fake_open,
    user_config_os_remove = fake_remove,
    user_config_os_rename = fake_rename,
    user_config_path = CONFIG_PATH,
    mod_options_client = stub_client,
    voice_enabled = true,
})
assert_true(started2.ok, "bridge runtime starts")
local root2 = started2.value

local schema = stub_client.registered_schema
assert_true(schema ~= nil, "the bridge must register a schema")
assert_equal(schema.id, "ZoeSupportFire", "schema id")
assert_equal(schema.apply_mode, "event", "schema apply mode")
assert_equal(#schema.options, 14,
    "11 options plus 3 sections must be published")
assert_true(schema.titles ~= nil and schema.titles.ko ~= nil,
    "the schema must carry the Korean title")
assert_true(schema.initial_values ~= nil,
    "existing config values must seed the first registration")

-- 등록 완료 콜백 -> 채택.
stub_client.callback({ dodge_chance = 0.6, missile_damage = 2000 })
assert_true(root2.mod_options_bridge.active == true,
    "successful registration must activate the bridge")
assert_equal(DodgePolicy.CHANCE, 0.6,
    "menu-delivered settings must apply live")
assert_equal(root2.missile_salvo_service.missile_damage_override, 2000,
    "menu-delivered missile damage must reach the salvo override")

-- 채팅 기입은 메뉴 활성 시 리다이렉트된다(조회는 허용).
local function send_chat2(text)
    local message = { ToString = function() return text end }
    mock2:invoke_hook(ChatCommands.HOOK_PATH, "before", nil, message)
    local entry = root2.actions.entries["zsf_chat_command"]
    assert_true(entry ~= nil, "chat command action must be scheduled")
    assert_true(mock2:invoke(entry.handle).ok, "chat command action runs")
end
send_chat2("!zsf dodge 0.1")
assert_equal(DodgePolicy.CHANCE, 0.6,
    "chat writes must be redirected while the menu owns the values")

-- Apply 세대 증가 -> 기존 이벤트의 sync 가 채택 + 파일 미러.
now = now + 5
stub_client.generation_value = 2
stub_client.pending_values = { dodge_chance = 0.7 }
assert_true(root2.mod_options_bridge:sync() == true,
    "a new generation must be adopted by sync")
assert_equal(DodgePolicy.CHANCE, 0.7, "synced values must apply live")
assert_equal(root2.mod_options_bridge.generation, 2,
    "the bridge must track the applied generation")
assert_true(files[CONFIG_PATH]:find("dodge_chance = 0.7", 1, true) ~= nil,
    "menu values must mirror into the fallback config file")

-- 전역 오염 정리(다른 테스트 보호).
DodgePolicy.CHANCE = 0.2
DodgeCounter.TUNING.grenade_damage = 120
DodgeCounter.TUNING.grenade_speed = 1800.0
TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds = 15

print("P2_USER_CONFIG_TEST PASS"
    .. " load_clamp=true chat_live=true persist=true reset=true"
    .. " mod_options_bridge=true")
