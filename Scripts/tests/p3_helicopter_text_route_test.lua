package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local Result = require("zsf.result")
local previous_ftext = rawget(_G, "FText")
local constructed = 0
rawset(_G, "FText", setmetatable({}, {
    __call = function(_, text)
        constructed = constructed + 1
        return { ToString = function() return text end }
    end,
}))

local language = "en"
local table_queries = 0
local root = { helicopter = {
    partner_ui_name_overrides = 0, partner_ui_name_failures = 0,
    partner_ui_description_overrides = 0, partner_ui_description_failures = 0,
    mounted_machinegun_text_updates = 0, mounted_machinegun_text_failures = 0,
} }
local ue = { api = {} }
function ue:static_find(path)
    assert(path == "/Script/Engine.Default__KismetInternationalizationLibrary",
        "UI strings only need the stock language reader")
    return Result.ok({})
end
function ue:method(_, name)
    assert(name == "GetCurrentLanguage")
    if language == false then return Result.err("unavailable") end
    -- Match the actual FString contract, including a misleading raw tostring.
    return Result.ok(setmetatable({ ToString = function() return language end }, {
        __tostring = function() return "FString: 0x1234" end,
    }))
end
function ue:is_valid(value)
    return value ~= nil and Result.ok(true) or Result.err("invalid_object")
end
local service = setmetatable({
    active = true, user_enabled = true, root = root, ue = ue,
    logger = { emit = function() end },
}, HelicopterService)
function service:pal_master_data_tables_default()
    table_queries = table_queries + 1
    error("UI text must not consult or register shared DataTables")
end
local function param(value)
    return { value = value, writes = 0,
        get = function(self) return self.value end,
        set = function(self, next_value)
            self.value = next_value
            self.writes = self.writes + 1
        end,
    }
end
local function character(id)
    return param({ ToString = function() return id end })
end
local function check(condition, message) assert(condition, message) end

-- Every supported language is available with no text table or schema loaded.
local cases = {
    { "ko-KR", "헬기 탑승", "발동하면 조이가", "기관총 사격" },
    { "en-US", "Helicopter Ride", "When activated, Zoe", "Machine Gun Fire" },
    { "ja-JP", "ヘリ搭乗", "発動するとゾーイ", "マシンガン射撃" },
    { "zh-Hans", "直升机搭乘", "发动后，佐伊", "机枪扫射" },
    { "ru-RU", "Полёт на вертолёте", "При активации Зои", "Огонь из пулемёта" },
    { "global", "Helicopter Ride", "When activated, Zoe", "Machine Gun Fire" },
    { false, "Helicopter Ride", "When activated, Zoe", "Machine Gun Fire" },
}
for _, expected in ipairs(cases) do
    language = expected[1]
    local name, description = param("stock name"), param("stock description")
    service:on_partner_skill_name(nil, nil, character("GrassBoss"), name)
    service:on_partner_skill_description(nil, nil, character("GrassBoss"), description)
    local machine_gun, source = service:mounted_machine_gun_text({})
    check(name.writes == 1 and name.value:ToString() == expected[2], "localized Zoe name")
    local body = description.value:ToString()
    check(description.writes == 1 and body:find(expected[3], 1, true) == 1,
        "localized Zoe description")
    check(body:find("\n", 1, true) ~= nil, "description keeps its gameplay paragraph break")
    check(machine_gun:ToString() == expected[4] and source == "localized_literal",
        "mounted label uses the same current language directly")
end
check(table_queries == 0, "all locales must avoid shared text table lookup")

-- A UI refresh observes a changed language rather than retaining a first-use value.
language = "ko"
check(service:mounted_machine_gun_text({}):ToString() == "기관총 사격", "language changes apply immediately")

for _, mode in ipairs({ "foreign", "disabled", "inactive" }) do
    service.active = mode ~= "inactive"
    service.user_enabled = mode ~= "disabled"
    local id = mode == "foreign" and "Lily" or "GrassBoss"
    local name, description = param("stock name"), param("stock description")
    local before = constructed
    service:on_partner_skill_name(nil, nil, character(id), name)
    service:on_partner_skill_description(nil, nil, character(id), description)
    check(name.writes == 0 and description.writes == 0, mode .. " preserves stock UI")
    check(constructed == before, mode .. " does not construct replacement text")
end
service.active, service.user_enabled = true, true

-- The mounted presenter modifies only the existing Aim label, never other skills.
local aim_writes, scans = 0, 0
local untouched = { SetSkillText = function() error("unrelated skill label changed") end }
local widget = {
    WBP_PalSkillEntry_Aim = { SetSkillText = function(_, text)
        check(text:ToString() == "기관총 사격", "Aim receives the localized literal")
        aim_writes = aim_writes + 1
    end },
    WBP_PalSkillEntry_Weapon = untouched,
    WBP_PalSkillEntry_E = untouched,
    WBP_PalSkillEntry_C = untouched,
}
function ue.api.FindAllOf()
    scans = scans + 1
    return { widget }
end
service.state = HelicopterService.STATES.ABSENT
check(service:refresh_mounted_machinegun_text().ok and scans == 0, "unmounted UI is untouched")
service.state = HelicopterService.STATES.MOUNTED
check(service:refresh_mounted_machinegun_text().ok and aim_writes == 1, "only mounted Aim label changes")
check(table_queries == 0, "mounted presenter must not consult shared text tables")

-- Fresh stock BP calls: (Self, World, PalInstanceID, OutText) and
-- (Self, World, CharacterID, Rank, OutText), with no ReturnValue slot.
local world, individual, utility = {}, {}, {}
local lookups, lookup_warnings = 0, 0
local lookup_mode = "zoe"
local original_method = ue.method
function service:pal_utility_default() return utility end
function ue:method_object(owner, method, actual_world, instance)
    lookups = lookups + 1
    check(owner == utility and method == "GetIndividualCharacterParameterByIstanceID",
        "formatted descriptions use the exact stock resolver")
    check(actual_world == world and instance.id == "selected", "callback arguments are unwrapped in order")
    if lookup_mode == "missing_resolver" or lookup_mode == "invalid_parameter" then
        return Result.err(lookup_mode)
    end
    return Result.ok(individual)
end
function ue:method(owner, method, ...)
    if owner ~= individual then return original_method(self, owner, method, ...) end
    check(method == "GetCharacterID", "individual is identified without scanning actors")
    if lookup_mode == "read_failure" then return Result.err("read_failure") end
    return Result.ok(lookup_mode == "foreign" and "Lily" or "GrassBoss")
end
function service.logger:emit(level, event)
    if event == "helicopter_partner_description_lookup_failed" then
        check(level == "WARN", "lookup failures warn once")
        lookup_warnings = lookup_warnings + 1
    end
end
for index = 1, 5 do
    language = cases[index][1]
    local formatted, ranked = param("stock body"), param("stock ranked body")
    local rank, untouched_name = param(2), param("Helicopter Ride Lv.2")
    service:on_partner_formatted_description(nil, param(world), param({ id = "selected" }), formatted)
    service:on_partner_fixed_rank_description(nil, param(world), character("GrassBoss"), rank, ranked)
    check(formatted.writes == 1 and ranked.writes == 1, "both stock formatter routes receive text")
    check(formatted.value:ToString() == ranked.value:ToString(), "ranked and instance descriptions agree")
    check(formatted.value:ToString():find(cases[index][3], 1, true) == 1, "formatter respects UI language")
    check(rank.writes == 0 and untouched_name.writes == 0, "description callbacks never write rank/name outputs")
end
for _, mode in ipairs({ "foreign", "missing_resolver", "invalid_parameter", "read_failure" }) do
    lookup_mode = mode
    local output = param("stock body")
    service:on_partner_formatted_description(nil, param(world), param({ id = "selected" }), output)
    check(output.writes == 0, mode .. " keeps the stock description")
end
check(lookup_warnings == 1, "repeated resolver failures emit only one warning")
lookup_mode = "zoe"
for _, mode in ipairs({ "disabled", "inactive", "invalid_world", "invalid_instance" }) do
    local before = lookups
    local output = param("stock body")
    service.active = mode ~= "inactive"
    service.user_enabled = mode ~= "disabled"
    service:on_partner_formatted_description(nil,
        param(mode ~= "invalid_world" and world or nil),
        param(mode ~= "invalid_instance" and { id = "selected" } or nil), output)
    check(lookups == before and output.writes == 0, mode .. " performs no resolver call or write")
end
service.active, service.user_enabled = true, true
local foreign_ranked = param("other character body")
service:on_partner_fixed_rank_description(nil, param(world), character("Lily"), param(5), foreign_ranked)
check(foreign_ranked.writes == 0, "fixed-rank route is also restricted to Zoe")
root.helicopter.partner_ui_description_failures = 0

-- Missing text support leaves stock outputs intact and reports a cosmetic failure.
rawset(_G, "FText", nil)
local name, description = param("stock name"), param("stock description")
service:on_partner_skill_name(nil, nil, character("GrassBoss"), name)
service:on_partner_skill_description(nil, nil, character("GrassBoss"), description)
local value, reason = service:mounted_machine_gun_text({})
check(name.writes == 0 and description.writes == 0, "unavailable FText keeps stock outputs")
check(root.helicopter.partner_ui_name_failures == 1 and root.helicopter.partner_ui_description_failures == 1,
    "both getter failures are recorded")
check(value == nil and reason == "text_unavailable", "mounted label reports unavailable text")
rawset(_G, "FText", previous_ftext)
print("PASS p3_helicopter_text_route_test locales=5 global_and_unreadable_fallbacks=2")
