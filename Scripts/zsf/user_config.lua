-- 사용자 설정(0.9.0): Pal\Saved\Config\ZoeSupportFire.lua 파일 하나가
-- 진실이다. Saved\ 는 UE 사용자 데이터라 창작마당 업데이트·배포 스윕·
-- 스팀 무결성 검사 어느 것도 건드리지 않는다. 형식은 Lua 테이블 -
-- 파서가 필요 없고 한국어 주석으로 자가 문서화되며, 로드는 빈 환경
-- 샌드박스(load(chunk, name, "t", {}))로 격리한다. 값 검증은 스키마
-- 기반 클램프: 잘못된 값은 조용히 죽는 대신 허용 범위로 보정하고
-- 경고를 남긴다. 적용은 전부 라이브 표면(매 사용 시 재판독되는 모듈
-- 테이블·서비스 필드)에 쓴다 - 틱·폴링 없음.
local Result = require("zsf.result")
local DodgePolicy = require("zsf.combat.dodge_policy")
local DodgeCounter = require("zsf.combat.dodge_counter")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")

local UserConfig = {}
UserConfig.__index = UserConfig

UserConfig.SCHEMA_VERSION = 1

-- 파일 생성 순서 = 이 배열 순서. alias 는 채팅 명령의 짧은 이름이다.
UserConfig.SCHEMA = {
    {
        key = "helicopter_flight_speed",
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
        label = "Mounted Pickup Radius (cm)",
        alias = "pickup",
        default = 5000.0,
        min = 0,
        max = 20000,
        kind = "number",
        desc = "탑승 중 아이템 수집 반경(cm, 다음 탑승부터 적용)",
    },
    {
        key = "missile_damage",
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

function UserConfig.new(root, api, logger, options)
    local opts = type(options) == "table" and options or {}
    return setmetatable({
        root = root,
        api = api,
        logger = logger,
        io_open = opts.io_open or io.open,
        os_remove = opts.os_remove or os.remove,
        os_rename = opts.os_rename or os.rename,
        path_override = opts.path,
        path = nil,
        values = {},
        loaded = false,
    }, UserConfig)
end

-- 경로가 없으면(nil) 파일 IO 는 전부 건너뛴다: 실게임에선
-- IterateGameDirectories 가 항상 있고(BPModLoaderMod 실증), 목 테스트
-- 환경에선 없어서 테스트 부팅이 실파일을 만들지 않는다.
function UserConfig:resolve_path()
    if self.path ~= nil then
        return self.path
    end
    if self.path_override ~= nil then
        self.path = self.path_override
        return self.path
    end
    local resolved = nil
    if type(self.api.IterateGameDirectories) == "function" then
        pcall(function()
            local dirs = self.api.IterateGameDirectories()
            local game = dirs and dirs.Game
            local absolute = game and game.__absolute_path
            if type(absolute) == "string" and absolute ~= "" then
                resolved = absolute
                    .. "\\Saved\\Config\\ZoeSupportFire.lua"
            end
        end)
    end
    self.path = resolved
    return self.path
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

-- 파일 내용 -> 검증된 값 테이블. 파일 부재는 정상(첫 부팅)이다.
function UserConfig:load_file()
    local path = self:resolve_path()
    if path == nil then
        return Result.ok(nil, "config_path_unavailable", "user_config_load")
    end
    local file = self.io_open(path, "r")
    if file == nil then
        return Result.ok(nil, "config_file_missing", "user_config_load")
    end
    local content = file:read("*a")
    file:close()
    local chunk, parse_error = load(
        content,
        "@ZoeSupportFire.config",
        "t",
        {}
    )
    if chunk == nil then
        return Result.err(
            "config_parse_failed",
            tostring(parse_error),
            "user_config_load"
        )
    end
    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" then
        return Result.err(
            "config_shape_invalid",
            "config file must return a table",
            "user_config_load"
        )
    end
    return Result.ok(data, "config_loaded", "user_config_load")
end

function UserConfig:validate(data)
    local values = {}
    local corrections = {}
    local source = type(data) == "table" and data or {}
    local known = {}
    for _, entry in ipairs(UserConfig.SCHEMA) do
        known[entry.key] = true
        local raw = source[entry.key]
        if raw == nil then
            values[entry.key] = entry.default
        else
            local value, corrected = clamp(entry, raw)
            values[entry.key] = value
            if corrected then
                corrections[#corrections + 1] = entry.key
            end
        end
    end
    local unknown = {}
    for key in pairs(source) do
        if known[key] ~= true then
            unknown[#unknown + 1] = tostring(key)
        end
    end
    return values, corrections, unknown
end

local function serialize_value(entry, value)
    if entry.kind == "boolean" then
        return value and "true" or "false"
    end
    if entry.kind == "integer" then
        return string.format("%d", math.floor(value + 0.5))
    end
    return string.format("%.4g", value)
end

-- 주석 포함 전체 재생성(템플릿 직렬화). 원자적 쓰기: tmp -> rename.
function UserConfig:save()
    local path = self:resolve_path()
    if path == nil then
        return Result.ok(false, "config_path_unavailable",
            "user_config_save")
    end
    local lines = {
        "-- ZoeSupportFire 사용자 설정",
        "-- 이 파일은 게임·모드 업데이트에도 유지됩니다"
            .. " (Pal\\Saved\\Config\\).",
        "-- 인게임 채팅으로도 변경할 수 있습니다: !zsf <이름> <값>",
        "--   예: !zsf rocket 0.25   /   !zsf voice off   /   !zsf help",
        "-- 잘못된 값은 허용 범위로 자동 보정됩니다.",
        "return {",
    }
    for _, entry in ipairs(UserConfig.SCHEMA) do
        local range = ""
        if entry.kind ~= "boolean" then
            range = string.format(" [%s~%s]",
                tostring(entry.min), tostring(entry.max))
        end
        lines[#lines + 1] = string.format(
            "    -- %s (기본 %s%s, 채팅 이름: %s)",
            entry.desc,
            serialize_value(entry, entry.default),
            range,
            entry.alias
        )
        lines[#lines + 1] = string.format(
            "    %s = %s,",
            entry.key,
            serialize_value(entry, self.values[entry.key])
        )
    end
    lines[#lines + 1] = "}"
    lines[#lines + 1] = ""
    local content = table.concat(lines, "\n")
    local temp_path = path .. ".tmp"
    local file = self.io_open(temp_path, "w")
    if file == nil then
        return Result.err(
            "config_write_failed",
            "cannot open " .. temp_path,
            "user_config_save"
        )
    end
    file:write(content)
    file:close()
    pcall(self.os_remove, path)
    local renamed = pcall(self.os_rename, temp_path, path)
    if not renamed then
        return Result.err(
            "config_rename_failed",
            "cannot rename " .. temp_path,
            "user_config_save"
        )
    end
    return Result.ok(true, "config_saved", "user_config_save")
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

-- 부팅 진입점: 로드(부재 시 기본값 파일 생성) -> 적용.
function UserConfig:start()
    local loaded = self:load_file()
    if not loaded.ok then
        -- 파싱 실패: 사용자의 파일을 덮어쓰지 않는다 - 기본값으로
        -- 구동하고 원인을 로그로 남긴다.
        self.values = select(1, self:validate(nil))
        self.logger:result("WARN", "user_config_invalid", loaded, {
            path = self.path,
        })
        self:apply()
        self.loaded = true
        return loaded
    end
    local values, corrections, unknown = self:validate(loaded.value)
    self.values = values
    if loaded.value == nil and self.path == nil then
        self.logger:emit("INFO", "user_config_file_unavailable", {
            reason = "game_directory_unresolved",
        })
    elseif loaded.value == nil then
        local saved = self:save()
        self.logger:emit("INFO", "user_config_created", {
            path = self.path,
            saved = saved.ok == true,
        })
    else
        self.logger:emit("INFO", "user_config_loaded", {
            corrections = table.concat(corrections, ","),
            overrides = self:changed_summary(),
            path = self.path,
            unknown_keys = table.concat(unknown, ","),
        })
    end
    self:apply()
    self.loaded = true
    return Result.ok(true, "user_config_started", "user_config_start")
end

-- 채팅 명령 진입점: 단일 키 갱신 -> 저장 -> 적용.
function UserConfig:set(key, raw_value)
    local entry = UserConfig.schema_entry(key)
    if entry == nil then
        return Result.err(
            "config_key_unknown",
            tostring(key),
            "user_config_set"
        )
    end
    local value, corrected = clamp(entry, raw_value)
    self.values[entry.key] = value
    self:apply()
    local saved = self:save()
    self.logger:emit("INFO", "user_config_set", {
        corrected = corrected,
        key = entry.key,
        saved = saved.ok == true,
        value = serialize_value(entry, value),
    })
    return Result.ok(
        { entry = entry, value = value, corrected = corrected },
        "config_value_set",
        "user_config_set"
    )
end

-- Mod Options 메뉴 채택 경로(0.9.1): 메뉴 Apply 가 넘긴 값 묶음을
-- 클램프해 일괄 채택하고, 적용 후 Saved 파일에 미러링한다(프레임워크
-- 부재 환경으로 저장 파일이 넘어가도 값이 이어진다).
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
    if changed then
        self:save()
    end
    return changed
end

function UserConfig:reset()
    self.values = select(1, self:validate(nil))
    self:apply()
    local saved = self:save()
    self.logger:emit("INFO", "user_config_reset", {
        saved = saved.ok == true,
    })
    return Result.ok(true, "config_reset", "user_config_reset")
end

function UserConfig:reload()
    return self:start()
end

return UserConfig
