local Result = require("zsf.result")

local PartnerIcon = {}
PartnerIcon.__index = PartnerIcon

local ICON_PATH = "/Game/Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon.T_ZSFPartnerIcon"
local LIBRARY_PACKAGE = "/Game/Pal/Blueprint/UI/System/BP_PalUIFunctionLibrary"
local HOOK_PATH = LIBRARY_PACKAGE .. ".BP_PalUIFunctionLibrary_C:GetPartnerSkillIcon"
local SYSTEM_LIBRARY = "/Script/Engine.Default__KismetSystemLibrary"
local HOOK_KEY = "zsf_partner_icon"
local PREPARE_KEY = "zsf_partner_icon_prepare"
local ZOE_CHARACTER_ID = "GrassBoss"

local function non_nil(value)
    return value ~= nil, "expected a value"
end

local function text_value(value)
    if type(value) == "string" then return value end
    return value:ToString()
end

function PartnerIcon.new(root, ue, logger, hooks, actions)
    root.partner_icon = {
        active = false, ready = false, callbacks = 0, replacements = 0,
        foreign_callbacks = 0, failures = 0, prepare_count = 0,
        texture_path = ICON_PATH,
    }
    return setmetatable({
        root = root, ue = ue, logger = logger, hooks = hooks, actions = actions,
        active = false, soft_icon = nil, epoch = 0, failure_logged = false,
    }, PartnerIcon)
end

function PartnerIcon:unavailable(result)
    self.root.partner_icon.ready = false
    self.root.partner_icon.failures = self.root.partner_icon.failures + 1
    self.root.partner_icon.last_failure = result.code
    if not self.failure_logged then
        self.failure_logged = true
        self.logger:result("WARN", "partner_icon_unavailable", result)
    end
    -- A cosmetic failure must leave the stock UI and combat services running.
    return Result.ok(false, "partner_icon_unavailable", "partner_icon_prepare")
end

-- Positional: (PalName, IsSubCoop, __WorldContext, SoftIconTexture, IsSquare).
-- 1.1 inserted IsSubCoop, the second partner skill some Pals have. Zoe has only
-- one, so her icon does not depend on it.
function PartnerIcon:on_icon(
    _context, character_id, _is_sub_coop, _world_context, soft_icon, is_square
)
    if not self.active or not self.root.active or self.root.map_loading
        or not self.root.partner_icon.ready or self.soft_icon == nil
    then return nil end
    local state = self.root.partner_icon
    state.callbacks = state.callbacks + 1
    local unwrapped = self.ue:unwrap_once(character_id)
    local valid_id, id = pcall(text_value, unwrapped.ok and unwrapped.value or character_id)
    if not valid_id or id ~= ZOE_CHARACTER_ID then
        state.foreign_callbacks = state.foreign_callbacks + 1
        return nil
    end

    -- Out-param wrappers belong to this synchronous callback. Never retain
    -- them or the caller's world. Roll back both outputs on a partial failure.
    local old_icon, old_square
    local read, failure = pcall(function()
        old_icon, old_square = soft_icon:get(), is_square:get()
    end)
    if read then
        read, failure = pcall(function()
            soft_icon:set(self.soft_icon)
            is_square:set(false)
        end)
        if not read then
            pcall(function() soft_icon:set(old_icon) end)
            pcall(function() is_square:set(old_square) end)
        end
    end
    if not read then
        self:unavailable(Result.err("partner_icon_output_failed", tostring(failure), "partner_icon_hook"))
        return nil
    end
    state.replacements = state.replacements + 1
    if state.last_applied_prepare ~= state.prepare_count then
        state.last_applied_prepare = state.prepare_count
        self.logger:emit("INFO", "partner_icon_applied", {
            character_id = id, texture_path = ICON_PATH,
        })
    end
    return nil
end

function PartnerIcon:prepare(expected_epoch)
    if not self.active or not self.root.active or self.root.map_loading
        or self.epoch ~= expected_epoch
    then return Result.ok(false, "partner_icon_stale", "partner_icon_prepare") end
    self.root.partner_icon.prepare_count = self.root.partner_icon.prepare_count + 1
    local system = self.ue:static_find(SYSTEM_LIBRARY)
    if not system.ok then return self:unavailable(system) end

    -- Engine constructs a real FSoftObjectPtr; UE4SS's soft-property setter
    -- requires its TSoftObjectPtrUserdata copy, not a string or a UObject.
    -- This does not load the texture. Stock widgets retain their normal async
    -- loading path. Only the copied soft reference survives preparation.
    local path = self.ue:method(system.value, "MakeSoftObjectPath", non_nil, ICON_PATH)
    if not path.ok then return self:unavailable(path) end
    local soft = self.ue:method(system.value, "Conv_SoftObjPathToSoftObjRef", non_nil, path.value)
    if not soft.ok then return self:unavailable(soft) end
    local roundtrip = self.ue:method(system.value, "Conv_SoftObjectReferenceToString", non_nil, soft.value)
    if not roundtrip.ok then return self:unavailable(roundtrip) end
    local verified, actual = pcall(text_value, roundtrip.value)
    if not verified or actual ~= ICON_PATH then
        return self:unavailable(Result.err("partner_icon_path_mismatch", tostring(actual), "partner_icon_prepare"))
    end

    local hook = self.ue:static_find(HOOK_PATH)
    if not hook.ok then
        local loaded = self.ue:load_blueprint_class(LIBRARY_PACKAGE, "BP_PalUIFunctionLibrary_C")
        if not loaded.ok then return self:unavailable(loaded) end
        hook = self.ue:static_find(HOOK_PATH)
        if not hook.ok then return self:unavailable(hook) end
    end
    -- /Game Blueprint functions use RegisterHook's SECOND argument as their
    -- post callback; the third argument only applies to /Script functions.
    local registered = self.hooks:register_hook(HOOK_KEY, HOOK_PATH,
        function(...) return self:on_icon(...) end)
    if not registered.ok then return self:unavailable(registered) end
    self.soft_icon = soft.value
    self.root.partner_icon.ready = true
    self.root.partner_icon.last_failure = nil
    self.logger:emit("INFO", "partner_icon_ready", { texture_path = actual })
    return Result.ok(true, "partner_icon_ready", "partner_icon_prepare")
end

function PartnerIcon:start()
    if self.active then return Result.ok(false, "partner_icon_already_started", "partner_icon_start") end
    self.active = true
    self.epoch = self.epoch + 1
    self.failure_logged = false
    self.root.partner_icon.active = true
    local epoch = self.epoch
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule_unique(PREPARE_KEY, 0, token,
        function() return self:prepare(epoch) end)
    if not scheduled.ok then return self:unavailable(scheduled) end
    return Result.ok(true, "partner_icon_started", "partner_icon_start")
end

function PartnerIcon:clear(reason)
    self.active = false
    self.epoch = self.epoch + 1
    self.soft_icon = nil
    self.root.partner_icon.active = false
    self.root.partner_icon.ready = false
    return Result.combine("partner_icon_clear", {
        self.actions:cancel(PREPARE_KEY, reason or "partner_icon_clear"),
        self.hooks:unregister(HOOK_KEY, reason or "partner_icon_clear"),
    })
end

return PartnerIcon
