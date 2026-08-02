local Result = require("zsf.result")
local WeaponIdentity = require("zsf.combat.weapon_identity")

local ExplosiveDamageProtection = {}
ExplosiveDamageProtection.__index = ExplosiveDamageProtection

local HOOK_KEY = "p2_explosive_damage_boundary"
local HOOK_PATH = "/Script/Pal.PalUtility:ProcessDamageAndPlayEffectsByDamageInfo"
local PAL_UTILITY_CLASS = "/Script/Pal.PalUtility"
local ID = WeaponIdentity.STATUS
local MAX_EVENT_SIGNATURES = 64

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

function ExplosiveDamageProtection.new(root, ue, logger, hooks)
    root.explosive_damage_protection = {
        active = false,
        armed = false,
        handled_event_count = 0,
        hostile_passthrough_count = 0,
        last_disposition = "NONE",
        protected_event_count = 0,
        unrelated_passthrough_count = 0,
    }
    return setmetatable({
        action = nil,
        hooks = hooks,
        identity = WeaponIdentity.new(ue),
        logger = logger,
        pal_utility = nil,
        record = nil,
        root = root,
        seen = {},
        seen_order = {},
        ue = ue,
    }, ExplosiveDamageProtection)
end

function ExplosiveDamageProtection:bind_action(action)
    self.action = action
end

function ExplosiveDamageProtection:get_pal_utility()
    if self.pal_utility ~= nil then
        local valid = self.ue:is_valid(self.pal_utility)
        if valid.ok then
            return Result.ok(
                self.pal_utility,
                "cached_pal_utility",
                "explosive_damage_utility"
            )
        end
        self.pal_utility = nil
    end
    local class = self.ue:static_find(PAL_UTILITY_CLASS)
    if not class.ok then
        return class
    end
    local cdo = self.ue:method_object(class.value, "GetCDO")
    if not cdo.ok then
        return cdo
    end
    self.pal_utility = cdo.value
    return cdo
end

function ExplosiveDamageProtection:start()
    local state = self.root.explosive_damage_protection
    if state.active == true then
        return Result.ok(false, "damage_protection_already_started", "damage_protection_start")
    end
    local registered = self.hooks:register_hook(
        HOOK_KEY,
        HOOK_PATH,
        function(_, attacker, defender, damage_info)
            return self:on_damage(attacker, defender, damage_info)
        end,
        nil
    )
    if not registered.ok then
        return registered
    end
    state.active = true
    self.logger:emit("INFO", "explosive_damage_protection_started", {
        boundary = HOOK_PATH,
        global_invulnerability = false,
        world_actor_scan = false,
    })
    return Result.ok(true, "damage_protection_started", "damage_protection_start")
end

function ExplosiveDamageProtection:arm(record)
    if self.root.explosive_damage_protection.active ~= true then
        return Result.err("damage_protection_inactive", "service is not active", "damage_protection_arm")
    end
    if type(record) ~= "table"
        or (record.weapon ~= ID.GRENADE
            and record.weapon ~= ID.ROCKET_LAUNCHER)
        or type(record.action_id) ~= "number"
        or record.attacker == nil
        or type(record.attacker_address) ~= "string"
    then
        return Result.err("invalid_damage_protection_record", "record is incomplete", "damage_protection_arm")
    end
    if self.record ~= nil then
        return Result.err("damage_protection_already_armed", tostring(self.record.action_id), "damage_protection_arm")
    end
    self.record = record
    self.seen = {}
    self.seen_order = {}
    self.root.explosive_damage_protection.armed = true
    self.root.explosive_damage_protection.last_disposition = "ARMED"
    self.logger:emit("INFO", "explosive_damage_protection_armed", {
        action_id = record.action_id,
        attacker_address = record.attacker_address,
        weapon = record.weapon,
    })
    return Result.ok(true, "damage_protection_armed", "damage_protection_arm")
end

function ExplosiveDamageProtection:disarm(reason)
    local record = self.record
    self.record = nil
    self.seen = {}
    self.seen_order = {}
    self.root.explosive_damage_protection.armed = false
    if record == nil then
        return Result.ok(false, "damage_protection_not_armed", "damage_protection_disarm")
    end
    self.logger:emit("INFO", "explosive_damage_protection_disarmed", {
        action_id = record.action_id,
        reason = reason or "unspecified",
    })
    return Result.ok(true, "damage_protection_disarmed", "damage_protection_disarm")
end

function ExplosiveDamageProtection:stable_address(object, operation)
    local first = self.ue:address(object)
    local second = self.ue:address(object)
    if not first.ok or not second.ok then
        return Result.err("damage_actor_address_unavailable", operation, operation)
    end
    local first_text = tostring(first.value)
    local second_text = tostring(second.value)
    if first_text ~= second_text then
        return Result.err("damage_actor_address_unstable", first_text .. " -> " .. second_text, operation)
    end
    return Result.ok(first_text, "stable_damage_actor_address", operation)
end

function ExplosiveDamageProtection:relationship(attacker, defender)
    local utility = self:get_pal_utility()
    if not utility.ok then
        return "UNKNOWN", utility.code
    end
    local friend = self.ue:method(
        utility.value,
        "IsFriend",
        exact_boolean,
        attacker,
        defender
    )
    local enemy = self.ue:method(
        utility.value,
        "IsEnemy",
        exact_boolean,
        attacker,
        defender
    )
    if not friend.ok or not enemy.ok then
        return "UNKNOWN", not friend.ok and friend.code or enemy.code
    end
    if friend.value == true and enemy.value == false then
        return "ALLY", "friend_true_enemy_false"
    end
    if friend.value == false and enemy.value == true then
        return "HOSTILE", "friend_false_enemy_true"
    end
    if friend.value == false and enemy.value == false then
        return "NEUTRAL", "friend_false_enemy_false"
    end
    return "UNKNOWN", "relationship_conflict"
end

function ExplosiveDamageProtection:remember(signature)
    if self.seen[signature] == true then
        return false
    end
    self.seen[signature] = true
    self.seen_order[#self.seen_order + 1] = signature
    if #self.seen_order > MAX_EVENT_SIGNATURES then
        local oldest = table.remove(self.seen_order, 1)
        self.seen[oldest] = nil
    end
    return true
end

function ExplosiveDamageProtection:protect(damage_info_param, info)
    local mutated = Result.call(
        "explosive_damage_zero",
        function()
            info.NoDamage = true
            info.bAttackableToFriend = false
            info.NativeDamageValue = 0
            info.BasePower = 0
            info.RedirectDamageValue = 0
            return true
        end,
        function(value)
            return value == true, "damage structure mutation failed"
        end
    )
    if not mutated.ok then
        return mutated
    end
    return self.ue:method(damage_info_param, "set", nil, info)
end

function ExplosiveDamageProtection:on_damage(
    attacker_param,
    defender_param,
    damage_info_param
)
    local state = self.root.explosive_damage_protection
    local record = self.record
    if state.active ~= true or record == nil or self.action == nil then
        state.unrelated_passthrough_count = state.unrelated_passthrough_count + 1
        return nil
    end
    local current = self.action:validate_damage_record(record)
    if not current.ok then
        state.unrelated_passthrough_count = state.unrelated_passthrough_count + 1
        return nil
    end
    local attacker = self.ue:unwrap_once(attacker_param)
    local defender = self.ue:unwrap_once(defender_param)
    local damage_info = self.ue:unwrap_once(damage_info_param)
    if not attacker.ok or not defender.ok or not damage_info.ok then
        state.unrelated_passthrough_count = state.unrelated_passthrough_count + 1
        return nil
    end
    local attacker_address = self:stable_address(attacker.value, "damage_attacker_address")
    local defender_address = self:stable_address(defender.value, "damage_defender_address")
    if not attacker_address.ok or not defender_address.ok
        or attacker_address.value ~= record.attacker_address
    then
        state.unrelated_passthrough_count = state.unrelated_passthrough_count + 1
        return nil
    end
    local info = damage_info.value
    local info_attacker = self.ue:member(info, "Attacker", nil)
    local weapon_type = self.ue:member(info, "WeaponType", nil)
    if not info_attacker.ok or not weapon_type.ok then
        state.unrelated_passthrough_count = state.unrelated_passthrough_count + 1
        return nil
    end
    local info_attacker_address = self:stable_address(
        info_attacker.value,
        "damage_info_attacker_address"
    )
    local identity = self.identity:normalize_weapon_type(weapon_type.value)
    if not info_attacker_address.ok
        or info_attacker_address.value ~= record.attacker_address
        or not identity.ok
        or identity.value.status ~= record.weapon
    then
        state.unrelated_passthrough_count = state.unrelated_passthrough_count + 1
        return nil
    end
    local signature = table.concat({
        tostring(record.action_id),
        defender_address.value,
        tostring(identity.value.raw),
        tostring(info.NativeDamageValue),
        tostring(info.BasePower),
    }, "|")
    if not self:remember(signature) then
        self.logger:emit("DEBUG", "explosive_damage_duplicate_noop", {
            action_id = record.action_id,
            defender_address = defender_address.value,
        })
        return nil
    end

    local disposition, reason = self:relationship(attacker.value, defender.value)
    local protected = disposition ~= "HOSTILE"
    if protected then
        local zeroed = self:protect(damage_info_param, info)
        if not zeroed.ok then
            self.logger:result("ERROR", "explosive_damage_protection_failed", zeroed, {
                action_id = record.action_id,
                disposition = disposition,
            })
            return nil
        end
        state.protected_event_count = state.protected_event_count + 1
    else
        state.hostile_passthrough_count = state.hostile_passthrough_count + 1
    end
    state.handled_event_count = state.handled_event_count + 1
    state.last_disposition = disposition
    self.action:record_damage_event(record, disposition, protected)
    self.logger:emit("INFO", "explosive_damage_boundary", {
        action_id = record.action_id,
        defender_address = defender_address.value,
        disposition = disposition,
        damage_zeroed = protected,
        reason = reason,
        weapon = record.weapon,
    })
    return nil
end

function ExplosiveDamageProtection:clear(reason)
    local disarmed = self:disarm(reason or "damage_protection_clear")
    self.pal_utility = nil
    self.root.explosive_damage_protection.active = false
    local unregistered = self.hooks:unregister(
        HOOK_KEY,
        reason or "damage_protection_clear"
    )
    return Result.combine("damage_protection_clear", { disarmed, unregistered })
end

ExplosiveDamageProtection.HOOK_PATH = HOOK_PATH

return ExplosiveDamageProtection
