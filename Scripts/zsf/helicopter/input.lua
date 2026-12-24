-- Which keys the player uses for firing and for interaction, and whether they are down.
local Support = require("zsf.helicopter.support")
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local Input = {}

-- Names in the game's own key settings. Each covers keyboard, mouse and gamepad.
local ACTIONS = {
    fire = { "WeaponUse" },
    interact = { "Coop", "ReloadAndCoop" },
}
local REFRESH_SECONDS = 1.0

function Input:key(name)
    local key = self.input_keys[name]
    if key == nil then
        local fname = self.ue:fname(name)
        if not fname.ok then
            return nil
        end
        key = { KeyName = fname.value }
        self.input_keys[name] = key
    end
    return key
end

function Input:local_player_input()
    local player_input = self:get_property(self.player_controller, "PlayerInput")
    if player_input ~= nil then
        return player_input
    end
    local utility = self:pal_utility_default()
    if utility == nil then
        return nil
    end
    local called, value = reflected_call(
        utility, "GetLocalPalPlayerInput", self.player_controller
    )
    value = called and unwrap(value) or nil
    return self:is_valid(value) and value or nil
end

-- The names of all keys of these actions, or nil when the game did not answer for one of them.
function Input:read_mapped_keys(player_input, actions)
    local names, seen = {}, {}
    for _, action in ipairs(actions) do
        local name, mappings = self.ue:fname(action), {}
        if not name.ok or not self.ue:method(
            player_input, "GetActionMappingByName", nil, name.value, mappings
        ).ok then
            return nil
        end
        for _, mapping in ipairs(mappings) do
            local ok, key = pcall(function()
                return reflected_value_text(unwrap(unwrap(unwrap(mapping).Key).KeyName))
            end)
            if ok and key ~= "" and key ~= "<nil>" and not seen[key] then
                seen[key] = true
                names[#names + 1] = key
            end
        end
    end
    return names
end

-- The keys for "fire" or "interact", read again once a second. When the game does not answer,
-- the keys stay: a key that is held at that moment would otherwise seem to be released.
function Input:mapped_keys(use, now)
    local mapping = self.key_mappings[use]
    if mapping ~= nil and now < mapping.refresh_at then
        return mapping.keys
    end
    local player_input = self:local_player_input()
    local address = player_input ~= nil and self:address(player_input) or nil
    if mapping == nil or address == nil or mapping.address ~= address then
        mapping = { address = address, keys = {}, text = mapping and mapping.text }
        self.key_mappings[use] = mapping
        if use == "interact" then
            -- A press that began with the old keys would never end.
            self.mounted_interact_cycle = nil
            self.mounted_native_interact_seen = false
        end
    end
    mapping.refresh_at = now + REFRESH_SECONDS
    if address ~= nil then
        mapping.keys = self:read_mapped_keys(player_input, ACTIONS[use]) or mapping.keys
    end
    local text = table.concat(mapping.keys, ",")
    if text ~= mapping.text then
        mapping.text = text
        self.logger:emit(
            text ~= "" and "INFO" or "WARN",
            text ~= "" and "helicopter_keys_resolved" or "helicopter_keys_unavailable",
            { actions = table.concat(ACTIONS[use], ","), keys = text }
        )
    end
    return mapping.keys
end

function Input:mounted_machinegun_fire_input_down(now)
    local controller = self.player_controller
    if not self:is_valid(controller) then
        return false
    end
    for _, name in ipairs(self:mapped_keys("fire", now)) do
        local key = self:key(name)
        local ok, down = pcall(function() return key ~= nil and controller:IsInputKeyDown(key) end)
        if ok and unwrap(down) == true then
            return true
        end
    end
    return false
end

-- Whether the key is down, and for how many seconds. The time is only read for a key that is
-- down, or when the game does not say whether it is.
function Input:primary_interact_input_state(now)
    local controller = self.player_controller
    if not self:is_valid(controller) then
        return false, 0.0
    end
    local is_down, held_seconds = false, 0.0
    for _, name in ipairs(self:mapped_keys("interact", now)) do
        local key = self:key(name)
        local ok, down = pcall(function() return key ~= nil and controller:IsInputKeyDown(key) end)
        down = ok and unwrap(down) == true
        is_down = is_down or down
        if down or not ok then
            local read, held = pcall(function() return controller:GetInputKeyTimeDown(key) end)
            held_seconds = math.max(held_seconds, read and tonumber(unwrap(held)) or 0.0)
        end
    end
    return is_down, held_seconds
end

return Input
