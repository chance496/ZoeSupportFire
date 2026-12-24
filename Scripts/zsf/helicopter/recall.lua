-- Zoe being recalled, and the world being left.
--
-- A recall never destroys Zoe. The game switches her actor off and uses the same one again at
-- the next summon, so whatever a ride changed on her stays until it is put back. A recall
-- therefore ends the helicopter session the ordinary way: the player gets off, both are put
-- back as they were, the helicopter is removed. Then everything of that deployment is dropped.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local PARTNER_PREPARE_KEY = Constants.PARTNER_PREPARE_KEY
local PLAYER_VISUAL_RESTORE_KEY = Constants.PLAYER_VISUAL_RESTORE_KEY
local STATES = Constants.STATES
local ZOE_VISUAL_RESTORE_KEY = Constants.ZOE_VISUAL_RESTORE_KEY
local unwrap = Support.unwrap

local Recall = {}

-- Twice the time an ordinary get-off may take. A recall must never leave the helicopter locked,
-- so what is not done by then is let go.
local RETIREMENT_TICK_LIMIT = CONFIG.dismount_retry_limit * 2

-- The deployment a running session belongs to. A recall moves the root on to the next number
-- while the session still has to be ended, and everything the session noted has the old one.
function Recall:session_deployment()
    return self.session_deployment_serial or self.root.deployment_serial
end

function Recall:is_session_open()
    return self.state ~= STATES.ABSENT or self.mounted_session ~= nil
end

-- A callback that is already on its way finds its record retired and does nothing.
local function retire(record)
    if type(record) ~= "table" then
        return
    end
    record.finished, record.retired = true, true
    record.component, record.widget, record.snapshot = nil, nil, nil
end

-- Zoe is away or about to be: nothing may show her, move her or fire for her any more. Her AI
-- is not switched on again here, the game does that itself when it brings her back.
function Recall:retire_zoe_callbacks()
    retire(self.gun_fire)
    self.landing_assist_active = nil
    local ai = self.stopped_components.ai_actions
    if ai ~= nil and ai.holder == "landing" then
        self.stopped_components.ai_actions = nil
    end
    self:retire_character_visual_restore_context(ZOE_VISUAL_RESTORE_KEY)
    self.zoe_visual_restore_snapshot = nil
end

-- The world or the service ends: this also stops what belongs to the player.
function Recall:retire_all_callbacks()
    self:retire_zoe_callbacks()
    self:retire_character_visual_restore_context(PLAYER_VISUAL_RESTORE_KEY)
    retire(self.map_icon_local_restore_context)
end

-- Runs inside the game's own recall: only plain values here, the work follows in the next ticks.
function Recall:on_recall()
    self.recalled = true
    self:release_mounted_sp_lease(self.mounted_session)
    self:retire_zoe_callbacks()
    if not self:is_session_open() and self.proxy_cleanup_pending ~= true then
        self:forget_deployment("zoe_recalled")
        return
    end
    self.retiring = true
    self.retirement_ticks = 0
    self.resummon_request = nil
    self.recalled_while_riding = self.recalled_while_riding == true
        or self.state == STATES.BOARDING
        or self.state == STATES.MOUNTED
        or self.state == STATES.DISMOUNTING
    if self.dismount_contained == true then
        -- An earlier get-off was given up. Ask for it once more before letting go of it.
        self.native_getoff_transaction = nil
        self:restart_dismount_attempts()
    end
end

-- Right after the game's recall, unless she has been summoned again by now.
function Recall:after_recall()
    if self.recalled == true then
        self.actions:cancel(ZOE_VISUAL_RESTORE_KEY, "zoe_recalled")
        self.actions:cancel(PARTNER_PREPARE_KEY, "zoe_recalled")
    end
    if self.retiring == true then
        self:wake_tick_driver("zoe_recalled")
    elseif self.recalled == true then
        self:suspend_tick_driver("zoe_recalled")
    end
end

-- One step of ending the session of a recalled deployment. The tick does nothing else until it
-- is over, even when Zoe is already out again.
function Recall:update_retirement()
    self.retirement_ticks = (self.retirement_ticks or 0) + 1
    if self:is_session_open() and self.dismount_contained ~= true then
        if self.retirement_ticks > RETIREMENT_TICK_LIMIT then
            self:contain_unconfirmed_dismount("zoe_recalled")
        elseif self.state == STATES.DISMOUNTING then
            self:update_dismount(self:clock_now())
        else
            self:force_teardown("zoe_recalled")
        end
    end
    self:update_proxy_cleanup()
    local given_up = self.dismount_contained == true
    if self:is_session_open() and not given_up then
        return
    end
    if not given_up then
        self:put_zoe_away()
    end
    if self.proxy_cleanup_pending == true then
        return
    end
    if given_up then
        self.logger:emit("WARN", "helicopter_recall_dismount_unconfirmed", {
            ticks = self.retirement_ticks,
        })
    end
    self:forget_deployment("zoe_recalled")
end

-- At a recall the game switches off Zoe and her AI, but not while the player rides her, and ending
-- the ride switches parts of her on again. So both are switched off once more after the ride.
-- Otherwise she would stay in the world unseen and go on choosing attacks.
function Recall:put_zoe_away()
    local due = self.recalled_while_riding == true and self.recalled == true
    self.recalled_while_riding = false
    if not due or not self:is_valid(self.zoe) then
        return false
    end
    local body = self.ue:method(self.zoe, "SetActiveActor", nil, false)
    local controller = unwrap(self:get_property(self.zoe, "Controller"))
    local ai = self.ue:method(controller, "SetActiveAI", nil, false)
    local done = body.ok == true and ai.ok == true
    self.logger:emit(done and "INFO" or "WARN",
        "helicopter_ridden_zoe_put_away", {
            ai = ai.ok == true,
            body = body.ok == true,
        })
    return done
end

function Recall:forget_deployment(reason)
    -- A visibility pass still running for the player, or for Zoe when she is already out again,
    -- goes on. A snapshot without a running pass belongs to one that failed.
    local passes = self.character_visual_restore_contexts
    if passes[PLAYER_VISUAL_RESTORE_KEY] == nil then
        self.player_visual_restore_snapshot = nil
    end
    if passes[ZOE_VISUAL_RESTORE_KEY] == nil then
        self.zoe_visual_restore_snapshot = nil
    end
    self:empty_deployment_fields()
    if self.state ~= STATES.ABSENT then
        self:set_bp_state(STATES.ABSENT, reason)
    end
    self:empty_published_fields(reason)
end

-- LoadMapPre is the one moment in which the old world destroys its own objects: nothing of it may
-- be read or put back any more, so everything is dropped as it is. map_loading alone does not say
-- so: it stays set when the new world could not be taken up, and that world is alive.
function Recall:retire_map_loading_session_references(reason)
    local root = self.root
    if root.map_loading ~= true or root.map_cleanup_complete == true
        or root.map_retirement_active ~= true
        or root.map_retirement_epoch ~= root.map_transition_serial
    then
        return false
    end
    self:release_mounted_sp_lease(self.mounted_session)
    local epoch = self.root.map_retirement_epoch
    if self.map_session_references_retired == true
        and self.map_session_retirement_epoch == epoch
    then
        return true
    end
    reason = reason or "load_map_pre_retirement"
    self:retire_all_callbacks()
    self:empty_world_fields()
    self.state = STATES.ABSENT
    self:release_mounted_damage_reaction_hook(reason)
    self:empty_published_fields(reason)
    self.map_session_references_retired = true
    self.map_session_retirement_epoch = epoch
    self.logger:emit("INFO", "helicopter_map_session_references_retired", {
        reason = reason,
    })
    return true
end

return Recall
