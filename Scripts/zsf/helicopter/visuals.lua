-- Visibility of player and Zoe, helicopter model and texture.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local PLAYER_VISUAL_RESTORE_KEY = Constants.PLAYER_VISUAL_RESTORE_KEY
local ZOE_VISUAL_RESTORE_KEY = Constants.ZOE_VISUAL_RESTORE_KEY
local reflected_call, unwrap = Support.reflected_call, Support.unwrap

local Visuals = {}

function Visuals:character_hidden(actor, hidden, hide_actor)
    if not self:is_valid(actor) then
        return
    end
    if hide_actor ~= false then
        pcall(function()
            actor:SetActorHiddenInGame(hidden)
        end)
    end
    pcall(function()
        actor:SetVisibleCharacterMesh(not hidden)
    end)
    pcall(function()
        actor:SetVisibleHandAttachMesh(not hidden)
    end)
end

function Visuals:force_character_visible(actor)
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return false
    end
    local restored = true
    local function apply(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    apply(function() actor:SetActorHiddenInGame(false) end)
    apply(function() actor:SetVisibleCharacterMesh(true) end)
    apply(function() actor:SetVisibleHandAttachMesh(true) end)
    local mesh = nil
    pcall(function() mesh = actor:GetMesh() end)
    if self:is_valid(mesh) then
        -- Never propagate a visibility override through the mesh attachment
        -- tree. Pal actors contain hidden helper/collision components which
        -- become visible debug geometry when recursively unhidden.
        apply(function() mesh:SetHiddenInGame(false, false) end)
        apply(function() mesh:SetVisibility(true, false) end)
    end
    return restored
end

function Visuals:snapshot_character_visual(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local snapshot = { actor = actor }
    local function read(name, callback)
        local ok, value = pcall(callback)
        if ok then
            snapshot[name] = unwrap(value)
        end
    end
    read("actor_hidden", function()
        local value = actor.bHidden
        if value == nil then return nil end
        return unwrap(value) == true
    end)
    local mesh = nil
    pcall(function() mesh = actor:GetMesh() end)
    if self:is_valid(mesh) then
        snapshot.mesh = mesh
        read("mesh_visible", function() return mesh:IsVisible() == true end)
        read("mesh_hidden", function()
            local value = mesh.bHiddenInGame
            if value == nil then return nil end
            return unwrap(value) == true
        end)
    end
    return snapshot
end

function Visuals:restore_character_visual(snapshot)
    if type(snapshot) ~= "table" or not self:is_valid(snapshot.actor) then
        return false
    end
    local restored = true
    local function apply(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    if snapshot.mesh_visible ~= nil then
        apply(function()
            snapshot.actor:SetVisibleCharacterMesh(snapshot.mesh_visible)
            snapshot.actor:SetVisibleHandAttachMesh(snapshot.mesh_visible)
        end)
    end
    if self:is_valid(snapshot.mesh) and snapshot.mesh_hidden ~= nil then
        apply(function()
            snapshot.mesh:SetHiddenInGame(snapshot.mesh_hidden, false)
        end)
    end
    if snapshot.actor_hidden ~= nil then
        apply(function()
            snapshot.actor:SetActorHiddenInGame(snapshot.actor_hidden)
        end)
    end
    return restored
end

function Visuals:restore_expected_character_visual(snapshot)
    local restored = self:restore_character_visual(snapshot)
    if type(snapshot) == "table"
        and snapshot.actor_hidden ~= true
        and snapshot.mesh_visible ~= false
    then
        restored = self:force_character_visible(snapshot.actor) and restored
    end
    return restored
end

function Visuals:retire_character_visual_restore_context(key)
    local contexts = self.character_visual_restore_contexts
    local context = type(contexts) == "table" and contexts[key] or nil
    if type(context) ~= "table" then
        return false
    end
    rawset(context, "retired", true)
    rawset(context, "snapshot", nil)
    contexts[key] = nil
    return true
end

function Visuals:character_visual_matches(snapshot)
    if type(snapshot) ~= "table" or not self:is_valid(snapshot.actor) then
        return false
    end
    local expects_visible = snapshot.actor_hidden ~= true
        and snapshot.mesh_visible ~= false
    local actor_hidden = nil
    pcall(function()
        local value = snapshot.actor.bHidden
        if value ~= nil then
            actor_hidden = unwrap(value) == true
        end
    end)
    if actor_hidden == nil then
        local called, value = reflected_call(snapshot.actor, "IsHidden")
        value = unwrap(value)
        if called and type(value) == "boolean" then
            actor_hidden = value
        end
    end
    if expects_visible then
        if actor_hidden ~= false then
            return false
        end
    elseif snapshot.actor_hidden ~= nil
        and actor_hidden ~= snapshot.actor_hidden
    then
        return false
    end

    if self:is_valid(snapshot.mesh) then
        local visible = nil
        local visible_ok, visible_value = pcall(function()
            return snapshot.mesh:IsVisible()
        end)
        if visible_ok then
            visible_value = unwrap(visible_value)
            if type(visible_value) == "boolean" then
                visible = visible_value
            end
        end
        local hidden = nil
        pcall(function()
            local value = snapshot.mesh.bHiddenInGame
            if value ~= nil then
                hidden = unwrap(value) == true
            end
        end)
        if expects_visible then
            if visible ~= true or hidden == true then
                return false
            end
        else
            if snapshot.mesh_visible ~= nil
                and visible ~= snapshot.mesh_visible
            then
                return false
            end
            if snapshot.mesh_hidden ~= nil
                and hidden ~= snapshot.mesh_hidden
            then
                return false
            end
        end
    end
    return true
end

function Visuals:schedule_character_visual_restore_attempt(
    key,
    snapshot_field,
    role
)
    local pending = self[snapshot_field]
    if type(pending) ~= "table" then
        self:retire_character_visual_restore_context(key)
        return Result.ok(
            false,
            role .. "_visual_restore_not_pending",
            "helicopter_visual"
        )
    end
    local contexts = self.character_visual_restore_contexts
    local context = contexts[key]
    if type(context) ~= "table" or context.retired == true
        or context.snapshot ~= pending
        or context.runtime_generation ~= self.root.runtime_generation
    then
        self:retire_character_visual_restore_context(key)
        context = {
            retired = false,
            runtime_generation = self.root.runtime_generation,
            snapshot = pending,
        }
        contexts[key] = context
    end
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule(
        key,
        CONFIG.post_getoff_visual_restore_ms,
        token,
        function()
            if context.retired == true
                or context.snapshot ~= self[snapshot_field]
                or self.root.active ~= true
                or self.root.map_loading == true
                or self.root.runtime_generation
                    ~= context.runtime_generation
            then
                if self.character_visual_restore_contexts[key] == context then
                    self:retire_character_visual_restore_context(key)
                end
                return Result.ok(
                    false,
                    role .. "_visual_restore_lifetime_retired",
                    "helicopter_visual"
                )
            end
            pending.restore_attempts =
                (pending.restore_attempts or 0) + 1
            local restored = self:character_visual_matches(pending)
                or self:restore_expected_character_visual(pending)
            local matched_after = self:character_visual_matches(pending)
            if pending.restore_attempts
                < CONFIG.visual_restore_retry_limit
            then
                return self:schedule_character_visual_restore_attempt(
                    key,
                    snapshot_field,
                    role
                )
            end
            if restored and matched_after then
                self[snapshot_field] = nil
                self:retire_character_visual_restore_context(key)
                if self.player_visual_restore_snapshot == nil
                    and self.zoe_visual_restore_snapshot == nil
                then
                    self.visual_restore_blocked = false
                end
                return Result.ok(
                    true,
                    role .. "_visual_restore_verified",
                    "helicopter_visual"
                )
            end
            self.visual_restore_blocked = true
            self:retire_character_visual_restore_context(key)
            return Result.err(
                role .. "_visual_restore_unverified",
                "visibility did not stabilize inside the bounded retry window",
                "helicopter_visual",
                { attempts = pending.restore_attempts }
            )
        end
    )
    if not scheduled.ok then
        self:retire_character_visual_restore_context(key)
    end
    return scheduled
end

function Visuals:schedule_character_visual_restore(
    key,
    snapshot_field,
    snapshot,
    role
)
    if type(snapshot) ~= "table" then
        if type(self[snapshot_field]) == "table" then
            return Result.ok(
                false,
                role .. "_visual_restore_pending_preserved",
                "helicopter_visual"
            )
        end
        return Result.ok(false, "visual_snapshot_unavailable", "helicopter_visual")
    end
    self:retire_character_visual_restore_context(key)
    self.actions:cancel(key, "visual_restore_replaced")
    snapshot.restore_attempts = 0
    self[snapshot_field] = snapshot
    if not self.active or self.root.map_loading == true then
        local restored = self:restore_expected_character_visual(snapshot)
        local verified = restored and self:character_visual_matches(snapshot)
        if verified then
            self[snapshot_field] = nil
        else
            self.visual_restore_blocked = true
        end
        return Result.ok(
            verified,
            verified and role .. "_visual_restored_immediately"
                or role .. "_visual_restore_skipped",
            "helicopter_visual"
        )
    end
    return self:schedule_character_visual_restore_attempt(
        key,
        snapshot_field,
        role
    )
end

-- Shows a passenger the ride has hidden. The game may still have a visibility change of its own
-- waiting after a get-off, so the same is checked again for a while. That later pass changes
-- visibility only.
function Visuals:show_passenger(snapshot_field, schedule)
    local snapshot = self[snapshot_field]
    self[snapshot_field] = nil
    if type(snapshot) ~= "table" then
        return
    end
    self:restore_expected_character_visual(snapshot)
    if not schedule(self, snapshot).ok then
        self.visual_restore_blocked = true
    end
end

function Visuals:show_player()
    self:show_passenger("player_visual_snapshot", self.schedule_player_visual_restore)
end

function Visuals:show_zoe()
    self:show_passenger("zoe_visual_snapshot", self.schedule_zoe_visual_restore)
end

function Visuals:schedule_player_visual_restore(snapshot)
    return self:schedule_character_visual_restore(
        PLAYER_VISUAL_RESTORE_KEY,
        "player_visual_restore_snapshot",
        snapshot,
        "player"
    )
end

function Visuals:schedule_zoe_visual_restore(snapshot)
    return self:schedule_character_visual_restore(
        ZOE_VISUAL_RESTORE_KEY,
        "zoe_visual_restore_snapshot",
        snapshot,
        "zoe"
    )
end

return Visuals
