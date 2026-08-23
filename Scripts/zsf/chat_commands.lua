-- 인게임 채팅 명령(0.9.0): "!zsf <이름> <값>" 으로 사용자 설정을 라이브
-- 변경한다. 입력 표면은 /Script/Pal.PalPlayerState:EnterChat 네이티브
-- pre 훅(UE4SS 콘솔이 꺼진 기본 설치에서도 동작; BP post 미발화 교리와
-- 무관한 네이티브 함수), 피드백은 PalUtility.SendSystemAnnounce(노란
-- 상단 공지)다. 훅 콜스택 안에서는 텍스트 추출만 하고 처리 전부를
-- 0ms 예약 콜백으로 이관한다("변이는 예약 콜백으로" 법칙).
local Result = require("zsf.result")
local UserConfig = require("zsf.user_config")

local ChatCommands = {}
ChatCommands.__index = ChatCommands

ChatCommands.HOOK_KEY = "p2_zsf_chat_commands"
ChatCommands.HOOK_PATH = "/Script/Pal.PalPlayerState:EnterChat"
ChatCommands.PREFIX = "!zsf"
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local COMMAND_ACTION_KEY = "zsf_chat_command"

-- 래퍼(RemoteUnrealParam)/FText/FString/평문 어느 형태로 와도 문자열로
-- 읽는다 - 0.7.2/0.8.14 관용 판독 교리.
local function tolerant_text(ue, value)
    if value == nil then
        return nil
    end
    local unwrapped = value
    local once = ue:unwrap_once(value)
    if once.ok and once.value ~= nil then
        unwrapped = once.value
    end
    if type(unwrapped) == "string" then
        return unwrapped
    end
    local text = nil
    pcall(function()
        text = unwrapped:ToString()
    end)
    if type(text) == "string" then
        return text
    end
    text = tostring(unwrapped)
    if text:find("^FText:") or text:find("^FString:") then
        return nil
    end
    return text
end

function ChatCommands.new(root, ue, logger, hooks, user_config)
    return setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        hooks = hooks,
        user_config = user_config,
        registered = false,
        announce_failures = 0,
    }, ChatCommands)
end

function ChatCommands:start()
    if self.registered then
        return Result.ok(false, "chat_hook_current", "chat_commands_start")
    end
    local found = self.ue:static_find(ChatCommands.HOOK_PATH)
    if not found.ok then
        self.logger:result("WARN", "chat_hook_unavailable", found, {
            path = ChatCommands.HOOK_PATH,
        })
        return Result.ok(false, "chat_hook_unavailable",
            "chat_commands_start")
    end
    local registered = self.hooks:register_hook(
        ChatCommands.HOOK_KEY,
        ChatCommands.HOOK_PATH,
        function(_, message_param)
            return self:on_chat(message_param)
        end,
        nil
    )
    if not registered.ok then
        self.logger:result("WARN", "chat_hook_register_failed", registered, {
            path = ChatCommands.HOOK_PATH,
        })
        return registered
    end
    self.registered = true
    self.logger:emit("INFO", "chat_commands_ready", {
        path = ChatCommands.HOOK_PATH,
        prefix = ChatCommands.PREFIX,
    })
    return Result.ok(true, "chat_hook_registered", "chat_commands_start")
end

-- 훅 콜스택: 문자열 추출 + 접두 검사 + 예약뿐. 어떤 변이·공지도 여기서
-- 하지 않는다.
function ChatCommands:on_chat(message_param)
    if self.root.active ~= true then
        return nil
    end
    local text = tolerant_text(self.ue, message_param)
    if type(text) ~= "string" then
        return nil
    end
    local trimmed = text:match("^%s*(.-)%s*$")
    if trimmed:sub(1, #ChatCommands.PREFIX):lower()
        ~= ChatCommands.PREFIX
    then
        return nil
    end
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return nil
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    self.root.actions:schedule(
        COMMAND_ACTION_KEY,
        0,
        token,
        function()
            return self:handle_command(trimmed)
        end
    )
    return nil
end

function ChatCommands:announce(message)
    local posted = false
    pcall(function()
        local utility = self.ue:static_find(PAL_UTILITY_CDO)
        if not utility.ok then
            return
        end
        local context = self.root.missile_salvo_actor
        if context == nil or not self.ue:is_valid(context).ok then
            context = nil
            local found = self.ue:find_first("PalPlayerCharacter")
            if found.ok and found.value ~= nil
                and self.ue:is_valid(found.value).ok
            then
                context = found.value
            end
        end
        if context == nil then
            return
        end
        local sent = self.ue:method(
            utility.value,
            "SendSystemAnnounce",
            nil,
            context,
            message
        )
        posted = sent.ok
    end)
    if not posted then
        self.announce_failures = self.announce_failures + 1
    end
    self.logger:emit("INFO", "chat_command_reply", {
        message = message,
        posted = posted,
    })
    return posted
end

local function format_value(entry, value)
    if entry.kind == "boolean" then
        return value and "on" or "off"
    end
    if entry.kind == "integer" then
        return string.format("%d", math.floor(value + 0.5))
    end
    return string.format("%.4g", value)
end

local function parse_boolean(word)
    local lowered = tostring(word):lower()
    if lowered == "on" or lowered == "true" or lowered == "1"
        or lowered == "켜기" or lowered == "온"
    then
        return true
    end
    if lowered == "off" or lowered == "false" or lowered == "0"
        or lowered == "끄기" or lowered == "오프"
    then
        return false
    end
    return nil
end

function ChatCommands:reply_help()
    self:announce(
        "ZSF: !zsf <이름> <값> | !zsf list | !zsf reload | !zsf reset"
    )
    local names = {}
    for _, entry in ipairs(UserConfig.SCHEMA) do
        names[#names + 1] = entry.alias
    end
    self:announce("ZSF 이름: " .. table.concat(names, " "))
    return Result.ok(true, "chat_help", "chat_command")
end

function ChatCommands:reply_list()
    local parts = {}
    for _, entry in ipairs(UserConfig.SCHEMA) do
        parts[#parts + 1] = entry.alias .. "="
            .. format_value(entry, self.user_config.values[entry.key])
        if #parts == 6 then
            self:announce("ZSF: " .. table.concat(parts, " "))
            parts = {}
        end
    end
    if #parts > 0 then
        self:announce("ZSF: " .. table.concat(parts, " "))
    end
    return Result.ok(true, "chat_list", "chat_command")
end

-- 예약 콜백 문맥: 파싱 -> 갱신 -> 저장 -> 공지.
function ChatCommands:handle_command(text)
    local words = {}
    for word in text:gmatch("%S+") do
        words[#words + 1] = word
    end
    local command = words[2] and words[2]:lower() or "help"
    if command == "help" or command == "?" then
        return self:reply_help()
    end
    if command == "list" or command == "status" then
        return self:reply_list()
    end
    if command == "reload" then
        self.user_config:reload()
        self:announce("ZSF: 설정 파일을 다시 읽었습니다 ("
            .. self.user_config:changed_summary() .. ")")
        return Result.ok(true, "chat_reload", "chat_command")
    end
    if command == "reset" then
        local bridge = self.root.mod_options_bridge
        if type(bridge) == "table" and bridge.active == true then
            self:announce("ZSF: 설정은 ESC > Mod Options > 조이 강화"
                .. " 모드 의 Restore Defaults 를 사용해 주세요")
            return Result.ok(false, "chat_redirected_to_menu",
                "chat_command")
        end
        self.user_config:reset()
        self:announce("ZSF: 모든 설정을 기본값으로 되돌렸습니다")
        return Result.ok(true, "chat_reset", "chat_command")
    end
    local entry = UserConfig.schema_entry(command)
    if entry == nil then
        self:announce("ZSF: 모르는 이름입니다: " .. command
            .. " (!zsf help)")
        return Result.ok(false, "chat_key_unknown", "chat_command")
    end
    local raw = words[3]
    if raw == nil then
        self:announce("ZSF: " .. entry.alias .. "="
            .. format_value(entry, self.user_config.values[entry.key])
            .. " - " .. entry.desc)
        return Result.ok(true, "chat_value_shown", "chat_command")
    end
    -- Mod Options 메뉴가 활성(0.9.1)이면 값의 단일 출처는 메뉴다 -
    -- 채팅 기입을 허용하면 메뉴 표시값과 어긋나고 다음 Apply 가 채팅
    -- 변경을 덮는다. 조회(list/값 표시)는 그대로 허용한다.
    local bridge = self.root.mod_options_bridge
    if type(bridge) == "table" and bridge.active == true then
        self:announce("ZSF: 설정은 ESC > Mod Options > 조이 강화 모드"
            .. " 에서 변경해 주세요 (!zsf list 로 현재 값 확인)")
        return Result.ok(false, "chat_redirected_to_menu", "chat_command")
    end
    local value = nil
    if entry.kind == "boolean" then
        value = parse_boolean(raw)
        if value == nil then
            self:announce("ZSF: on 또는 off 로 입력해 주세요")
            return Result.ok(false, "chat_value_invalid", "chat_command")
        end
    else
        value = tonumber(raw)
        if value == nil then
            self:announce("ZSF: 숫자가 필요합니다: " .. tostring(raw))
            return Result.ok(false, "chat_value_invalid", "chat_command")
        end
    end
    local set = self.user_config:set(entry.key, value)
    if not set.ok then
        self:announce("ZSF: 적용 실패 (" .. tostring(set.code) .. ")")
        return set
    end
    local applied = set.value
    local suffix = applied.corrected and " (허용 범위로 보정됨)" or ""
    self:announce("ZSF: " .. entry.desc .. " = "
        .. format_value(entry, applied.value) .. suffix)
    return Result.ok(true, "chat_value_set", "chat_command")
end

return ChatCommands
