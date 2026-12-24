-- Names, descriptions and key guides of the partner skill panel.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local STATES = Constants.STATES
local comparable_text = Support.comparable_text
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local PartnerUi = {}

local MOUNTED_KEY_GUIDE_CLASS = "WBP_PalSkill_KeyGuide_C"
local PARTNER_PANEL_CLASS = "WBP_PartnerSkillInfo_C"

-- UI getters and the mounted Aim guide use these strings directly. Keep
-- text out of startup DataTable registration and resolve the current game
-- language when the UI requests it; global/unsupported languages use English.
local PARTNER_SKILL_TEXTS = {
    ko = {
        name = "헬기 탑승",
        description = "발동하면 조이가 무장헬기를 불러 함께 탑승하며, "
            .. "무장헬기 무기를 사용 가능하다.\n전투 중 다연장 미사일 "
            .. "런처로 사격하며, 피격시에 가끔씩 구르기로 공격을 "
            .. "회피하며, 수류탄으로 반격한다.",
        machine_gun = "기관총 사격",
    },
    en = {
        name = "Helicopter Ride",
        description = "When activated, Zoe calls in an armed helicopter "
            .. "and boards it with you, letting you use its weapons.\n"
            .. "In combat she fires a multi-guided missile launcher, "
            .. "occasionally dodge-rolls when hit, and counterattacks "
            .. "with a grenade.",
        machine_gun = "Machine Gun Fire",
    },
    ja = {
        name = "ヘリ搭乗",
        description = "発動するとゾーイが武装ヘリを呼び、共に搭乗して"
            .. "武装ヘリの武器を使用できる。\n戦闘中は多連装ミサイル"
            .. "ランチャーで射撃し、被弾時にはまれにローリングで攻撃を"
            .. "回避し、手榴弾で反撃する。",
        machine_gun = "マシンガン射撃",
    },
    ["zh-Hans"] = {
        name = "直升机搭乘",
        description = "发动后，佐伊会呼叫武装直升机并与你一同搭乘，"
            .. "可使用武装直升机的武器。\n战斗中她会使用多联装导弹"
            .. "发射器射击，受击时偶尔翻滚回避攻击，并以手榴弹反击。",
        machine_gun = "机枪扫射",
    },
    ru = {
        name = "Полёт на вертолёте",
        description = "При активации Зои вызывает боевой вертолёт и "
            .. "садится в него вместе с вами, позволяя использовать его "
            .. "вооружение.\nВ бою она стреляет из многозарядной "
            .. "ракетной установки, иногда уклоняется перекатом при "
            .. "попадании и контратакует гранатой.",
        machine_gun = "Огонь из пулемёта",
    },
}

local KISMET_INTERNATIONALIZATION_DEFAULT =
    "/Script/Engine.Default__KismetInternationalizationLibrary"

function PartnerUi:partner_skill_texts()
    local language = nil
    pcall(function()
        local library = self.ue:static_find(
            KISMET_INTERNATIONALIZATION_DEFAULT
        )
        if not library.ok then
            return
        end
        local read = self.ue:method(
            library.value,
            "GetCurrentLanguage",
            nil
        )
        if read.ok then
            -- 반환은 FString 래퍼다. 원시 tostring 은 "FString: <주소>"
            -- 를 돌려줘 언어 판별을 전멸시킨다(0.8.13 실게임 실증 -
            -- 훅이 한국어 DT 를 영어로 덮은 원인). 관용 판독 사다리
            -- (comparable_text: unwrap -> ToString -> tostring + 래퍼
            -- 문자열 강등)만 신뢰한다.
            language = comparable_text(read.value)
        end
    end)
    local texts = nil
    if type(language) == "string" and #language >= 2 then
        texts = PARTNER_SKILL_TEXTS[language]
        if texts == nil then
            local prefix = language:sub(1, 2)
            for code, entry in pairs(PARTNER_SKILL_TEXTS) do
                if code:sub(1, 2) == prefix then
                    texts = entry
                    break
                end
            end
        end
    end
    local selected = texts or PARTNER_SKILL_TEXTS.en
    local should_log = false
    if type(language) == "string" then
        if self.partner_text_language_logged ~= language then
            self.partner_text_language_logged = language
            should_log = true
        end
    elseif self.partner_text_language_logged == nil then
        self.partner_text_language_logged = "unreadable"
        should_log = true
    end
    if should_log then
        self.logger:emit("INFO", "helicopter_partner_text_language", {
            language = language == nil and "unreadable" or language,
            matched = texts ~= nil,
        })
    end
    return selected
end

function PartnerUi:mounted_machine_gun_text(_world_context)
    local ftext = rawget(_G, "FText")
    if ftext ~= nil then
        local created, value = pcall(function()
            return ftext(self:partner_skill_texts().machine_gun)
        end)
        if created and value ~= nil then
            return value, "localized_literal"
        end
    end
    return nil, "text_unavailable"
end

-- Only relabel the already-created RMB/Aim guide. Weapon Use, E and C stay
-- visible and usable, and no input or CanUse hook is involved.
function PartnerUi:refresh_mounted_machinegun_text()
    if self.state ~= STATES.MOUNTED then
        return Result.ok(
            0,
            "mounted_machinegun_text_not_active",
            "helicopter_machinegun_text"
        )
    end
    local find_all = self.ue.api and self.ue.api.FindAllOf
    if type(find_all) ~= "function" then
        return Result.err(
            "find_all_unavailable",
            MOUNTED_KEY_GUIDE_CLASS,
            "helicopter_machinegun_text"
        )
    end
    local found, widgets = pcall(find_all, MOUNTED_KEY_GUIDE_CLASS)
    if not found or type(widgets) ~= "table" then
        return Result.err(
            "mounted_key_guide_unavailable",
            reflected_value_text(widgets),
            "helicopter_machinegun_text"
        )
    end

    local updated = 0
    local text_source = "unresolved"
    for _, widget in ipairs(widgets) do
        if self:is_valid(widget) then
            local entry = nil
            pcall(function()
                entry = unwrap(widget.WBP_PalSkillEntry_Aim)
            end)
            if self:is_valid(entry) then
                local text_value, source =
                    self:mounted_machine_gun_text(widget)
                text_source = source
                if text_value ~= nil and pcall(function()
                    entry:SetSkillText(text_value)
                end) then
                    updated = updated + 1
                end
            end
        end
    end
    if updated == 0 then
        return Result.err(
            "mounted_machinegun_text_not_updated",
            text_source,
            "helicopter_machinegun_text"
        )
    end
    return Result.ok(
        updated,
        "mounted_machinegun_text_updated",
        "helicopter_machinegun_text"
    )
end

function PartnerUi:set_partner_toggle_ui_state(running, reason)
    running = running == true
    if not running then
        -- Restore native partner bookkeeping before publishing toggle-off or
        -- entering stock GetOff. This keeps HUD/reuse cleanup authoritative.
        self:start_component("partner_component", "ride")
    end
    if not self:is_valid(self.partner_component) then
        self.partner_toggle_ui_active = false
        return false
    end
    local running_ok, running_value = reflected_call(
        self.partner_component,
        "IsRunning"
    )
    local was_running = running_ok and unwrap(running_value) == true
    if not running_ok then
        pcall(function()
            was_running = unwrap(self.partner_component.bIsRunning) == true
        end)
    end
    local publish_toggle = running ~= self.partner_toggle_ui_active
        or (not running and was_running)
    local flags_ready = pcall(function()
        self.partner_component.bIsRunning = running
        -- A permanent riding toggle is running, but it is never an executing
        -- timed effect. Keeping this flag true makes the stock HUD enter its
        -- zero-second cooldown presentation.
        self.partner_component.bIsExecuting = false
        self.partner_component.bIsOverheat = false
    end)
    -- Native Stop is deliberately not called for this permanent toggle. It
    -- would enter the cooldown presentation even with a zero-second data row.
    -- Publish only the same toggle state consumed by stock riding-skill HUDs.
    local toggle_published = true
    if publish_toggle then
        toggle_published = select(1, reflected_call(
            self.partner_component,
            "CallOnToggleExecute_ToAll",
            running
        ))
    end
    local ready = flags_ready and toggle_published
    if ready then
        self.partner_toggle_ui_active = running
    elseif not running then
        self.partner_toggle_ui_active = false
    end
    if publish_toggle or not ready then
        self.logger:emit(
            ready and "INFO" or "WARN",
            "helicopter_partner_toggle_ui_state",
            {
                running = running,
                native_stop_called = false,
                reason = reason or "partner_toggle_ui",
                success = ready,
                toggle_event_dispatched = publish_toggle,
            }
        )
    end
    return ready
end

-- The stock HUD looks for a partner component only while a Pal is being
-- activated. When one is attached after that moment, the F-key panel would
-- stay hidden until the next summon, so run the same stock handler again.
function PartnerUi:refresh_native_partner_panel()
    local found = self.ue:find_all(PARTNER_PANEL_CLASS)
    local refreshed = 0
    for _, widget in ipairs(found.ok and found.value or {}) do
        local owner = self.ue:method_object(widget, "GetOwningPlayer")
        if owner.ok and self:is_same(owner.value, self.player_controller)
            and self.ue:method(widget, "OnActivateOtomo", nil).ok
        then
            refreshed = refreshed + 1
        end
    end
    self.logger:emit(refreshed > 0 and "INFO" or "WARN",
        "helicopter_partner_panel_refreshed", { panels = refreshed })
    return refreshed > 0
end

-- Provide GrassBoss text only when the native UI asks for it. Override that result;
-- every other character continues through the stock UI path unchanged.
function PartnerUi:on_partner_skill_name(
    _context_parameter,
    _return_value_parameter,
    character_id_parameter,
    out_text_parameter
)
    if not self.active then
        return nil
    end
    local character_id = reflected_value_text(character_id_parameter)
    if character_id ~= "GrassBoss" then
        return nil
    end

    local changed, error_message = pcall(function()
        if out_text_parameter == nil then
            error("partner skill name output parameter is unavailable")
        end
        local ftext = rawget(_G, "FText")
        if ftext == nil then
            error("FText is unavailable")
        end
        out_text_parameter:set(ftext(self:partner_skill_texts().name))
    end)
    if changed then
        if not self.partner_ui_name_override_logged then
            self.partner_ui_name_override_logged = true
            self.logger:emit("INFO", "helicopter_partner_ui_name_overridden", {
                character_id = character_id,
                display_name = self:partner_skill_texts().name,
            })
        end
    else
        if not self.partner_ui_name_failure_logged then
            self.partner_ui_name_failure_logged = true
            self.logger:emit("WARN", "helicopter_partner_ui_name_override_failed", {
                error = reflected_value_text(error_message),
            })
        end
    end
    return nil
end

-- The partner detail panels resolve their body text through a separate native
-- helper from the skill name. Supply only GrassBoss's output without adding
-- text rows or replacing its public HumanParameter text IDs.
function PartnerUi:on_partner_skill_description(
    _context_parameter,
    _world_context_parameter,
    character_id_parameter,
    out_text_parameter
)
    if not self.active then
        return nil
    end
    local character_id = reflected_value_text(character_id_parameter)
    if character_id ~= "GrassBoss" then
        return nil
    end

    local changed, error_message = pcall(function()
        if out_text_parameter == nil then
            error("partner skill description output parameter is unavailable")
        end
        local ftext = rawget(_G, "FText")
        if ftext == nil then
            error("FText is unavailable")
        end
        out_text_parameter:set(ftext(self:partner_skill_texts().description))
    end)
    if changed then
        if not self.partner_ui_description_override_logged then
            self.partner_ui_description_override_logged = true
            self.logger:emit(
                "INFO",
                "helicopter_partner_ui_description_overridden",
                {
                    character_id = character_id,
                    description = self:partner_skill_texts().description,
                }
            )
        end
    else
        if not self.partner_ui_description_failure_logged then
            self.partner_ui_description_failure_logged = true
            self.logger:emit(
                "WARN",
                "helicopter_partner_ui_description_override_failed",
                { error = reflected_value_text(error_message) }
            )
        end
    end
    return nil
end

function PartnerUi:partner_description_lookup_failed(reason)
    if not self.partner_description_lookup_warning_logged then
        self.partner_description_lookup_warning_logged = true
        self.logger:emit("WARN", "helicopter_partner_description_lookup_failed", {
            reason = reason,
        })
    end
    return nil
end

-- Current stock menu/Palbox graphs request the formatted body. These native
-- void functions pass Context followed by their declared parameters, with no
-- extra return-value argument. Only this synchronous call owns the wrappers.
function PartnerUi:on_partner_formatted_description(
    _context_parameter, world_context_parameter, instance_id_parameter, out_text_parameter
)
    if not self.active then return nil end
    local world = unwrap(world_context_parameter)
    local instance_id = unwrap(instance_id_parameter)
    if not self:is_valid(world) or instance_id == nil then
        return self:partner_description_lookup_failed("invalid_world_or_instance")
    end
    local utility = self:pal_utility_default()
    if not self:is_valid(utility) then
        return self:partner_description_lookup_failed("pal_utility_unavailable")
    end
    -- Istance is the spelling of the actual game function, not a typo here.
    local parameter = self.ue:method_object(utility,
        "GetIndividualCharacterParameterByIstanceID", world, instance_id)
    if not parameter.ok then
        return self:partner_description_lookup_failed(parameter.code)
    end
    local character_id = self.ue:method(parameter.value, "GetCharacterID", nil)
    if not character_id.ok or character_id.value == nil then
        return self:partner_description_lookup_failed(character_id.code)
    end
    return self:on_partner_skill_description(nil, world_context_parameter,
        character_id.value, out_text_parameter)
end

function PartnerUi:on_partner_fixed_rank_description(
    _context_parameter, world_context_parameter, character_id_parameter, _rank_parameter, out_text_parameter
)
    return self:on_partner_skill_description(nil, world_context_parameter,
        character_id_parameter, out_text_parameter)
end

return PartnerUi
