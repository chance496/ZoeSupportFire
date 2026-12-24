-- Ending a helicopter session and forced teardown.
local Constants = require("zsf.helicopter.constants")
local STATES = Constants.STATES

local Session = {}

function Session:set_bp_state(state, reason)
    local previous = self.state
    if previous == STATES.MOUNTED
        and state ~= STATES.MOUNTED
    then
        self:release_mounted_sp_lease(self.mounted_session)
    end
    self.state = state
    local root_state = self.root.helicopter
    root_state.state = state
    root_state.active = state ~= STATES.ABSENT
    self.logger:emit("INFO", "helicopter_state_changed", {
        state = state,
        reason = reason or "unspecified",
    })
    -- 피격마다 발화하는 탑승 전용 훅은 세션 동안에만 산다(#1372 회피).
    if state == STATES.ABSENT then
        self:release_mounted_damage_reaction_hook(reason)
    elseif previous == STATES.ABSENT then
        self:ensure_mounted_damage_reaction_hook()
    end
end

function Session:finish_session(reason)
    -- Native trigger release, component destruction and UI dispatch can call
    -- back into teardown before this stack unwinds. Keep one cleanup owner;
    -- pending GetOff and exceptions release the guard for a later retry.
    if self.finish_session_in_progress == true then
        return false
    end
    self.finish_session_in_progress = true
    self:release_mounted_sp_lease(self.mounted_session)
    local completed, result = pcall(self.finish_session_owned, self, reason)
    self.finish_session_in_progress = false
    if not completed then
        error(result, 0)
    end
    return result
end

function Session:finish_session_owned(reason)
    reason = reason or "session_finish"
    if self:is_native_getoff_retry_fenced() then
        return false
    end
    if self:is_passenger_restore_retry_fenced()
        and self:has_ride_residuals()
    then
        -- A direct lifecycle finish must honor the same wrapper boundary as
        -- restore_passengers.  In particular, do not immediately retry a
        -- retained damage/flight restore after OFF removed the GetOff fence.
        return false
    end
    self:set_partner_toggle_ui_state(false, reason)
    self:stop_mounted_machinegun_fire(reason)
    self:start_ride_components()
    if self.mounted_session ~= nil or self:has_ride_residuals() then
        self.dismount_next_state = STATES.ABSENT
        self.dismount_reason = reason
        if not self:restore_passengers(reason) then
            return false
        end
    end
    self:release_weapon("player", reason)
    self:release_weapon("zoe", reason)
    self:ground_zoe(reason)
    self:destroy_session_ride_marker()
    -- The helicopter is seen flying off, unless it was destroyed with Zoe or never got ready.
    self:begin_proxy_cleanup(
        self.controller_actor,
        reason,
        self.state ~= STATES.ABSENT
            and self.state ~= STATES.DESTROYED
            and not self:is_zoe_knocked_out()
    )
    local reboard_lease = self.post_dismount_reboard_lease
    if type(reboard_lease) == "table"
        and reboard_lease.session_token ~= nil
        and tostring(reboard_lease.session_token) == tostring(self.session_token)
    then
        self:clear_post_dismount_reboard_lease("bound_session_finished")
    end
    -- zoe_movement_snapshot 은 여기서 지우지 않는다. 복원이 유예된 채
    -- 세션이 끝났다면 이 스냅샷이 조이의 지상 원본을 아는 유일한 기록이고,
    -- 다음 세션의 스냅샷 가드와 복원이 이어받아 소비한다. 같은 월드의
    -- 같은 조이라 값은 그대로 유효하다 (2026-08-17 체공 고착 보고).
    -- 회수·맵 전환·전체 해체는 fields.lua 의 목록대로 지운다.
    self:empty_ride_fields()
    if type(self.resummon_request) == "table" then
        self.resummon_request.eligible_tick = math.max(
            tonumber(self.resummon_request.eligible_tick) or 0,
            (self.tick_serial or 0) + 1
        )
    end
    self:set_bp_state(STATES.ABSENT, reason)
    -- 세션이 끝나 무기 서비스 유예가 풀려도, 유예 중 대기하던 무기 거래를
    -- 다시 굴릴 신호가 없으면 다음 우연한 이벤트까지 수십 초 정지한다
    -- (2026-08-17 16:28 로그: 하차 직전 예약이 20초 정지해 AI 가 맨손
    -- 근접으로 폴백). 종료 직후 전이 틱을 한 번 예약해 재가동한다.
    if type(self.root.schedule_service_observation) == "function"
        and self.root.active == true
    then
        self.root:schedule_service_observation(0)
    end
    if self.recalled == true or self.retiring == true then
        -- Zoe is put away, or already back at the player's side: her fall is not watched.
        return true
    end
    self:watch_weapon_after_ride()
    -- 낙하 도중 재소환하면 진행 중이던 착지 보조가 새 세션에 양보하고
    -- 끝난다(superseded_by_new_session). 그 세션이 하차 없이 끝나면 아무도
    -- 낙하를 재개하지 않아 조이가 전투 액션 루트모션으로 공중에 남는다
    -- (2026-08-18 22:38 로그: supersede 2건 final_mode=3 후 체공 재보고).
    -- 세션이 끝나는 지금 조이가 공중이면 보조를 다시 연다. 보조는 지상을
    -- 확인하면 조용히 닫히므로 지상 종료에는 비용이 없다.
    local airborne_state = self:zoe_airborne_snapshot()
    if airborne_state ~= nil
        and airborne_state.airborne_mode
        and not airborne_state.base_present
    then
        self.logger:emit("INFO", "helicopter_session_finish_airborne", {
            reason = reason,
            z = airborne_state.z or "unavailable",
        })
        self:begin_post_dismount_landing_assist("session_finish_airborne")
    end
    return true
end

function Session:force_teardown(reason)
    if self:retire_map_loading_session_references(reason) then
        return true
    end
    self:release_mounted_sp_lease(self.mounted_session)
    if self.state == STATES.MOUNTED
        or self.state == STATES.BOARDING
        or self.state == STATES.DISMOUNTING
        or self.mounted_session ~= nil
    then
        self.dismount_next_state = STATES.ABSENT
        self.dismount_reason = reason or "forced_teardown"
        if not self:restore_passengers(reason or "forced_teardown") then
            return false
        end
    end
    return self:finish_session(reason or "forced_teardown")
end

return Session
