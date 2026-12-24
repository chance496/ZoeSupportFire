-- Zoe's flight state and the assisted landing after getting off.
local Result = require("zsf.result")
local Support = require("zsf.helicopter.support")
local reflected_call, unwrap = Support.reflected_call, Support.unwrap

local Landing = {}

function Landing:snapshot_zoe_state()
    if not self:is_valid(self.zoe) then
        self.zoe_state_snapshot = nil
        return false
    end
    local snapshot = {}
    local function read(name, callback)
        local ok, value = pcall(callback)
        if ok then
            snapshot[name] = unwrap(value)
        end
    end
    read("actor_collision", function()
        return self.zoe:GetActorEnableCollision() == true
    end)
    read("can_be_damaged", function()
        local value = self.zoe.bCanBeDamaged
        if value == nil then return nil end
        return unwrap(value) == true
    end)
    read("active_collision_movement", function()
        local value = self.zoe.bActiveCollisionMovement
        if value == nil then return nil end
        return unwrap(value) == true
    end)
    read("otomo_collision_profile", function()
        local value = self.zoe.bOtomoCollisionProfile
        if value == nil then return nil end
        return unwrap(value) == true
    end)

    local capsule = self:capsule_component(self.zoe)
    if self:is_valid(capsule) then
        snapshot.capsule = capsule
        read("capsule_collision", function()
            return capsule:GetCollisionEnabled()
        end)
        read("capsule_profile", function()
            return capsule:GetCollisionProfileName()
        end)
    end

    self.zoe_state_snapshot = snapshot
    return true
end

function Landing:restore_zoe_state(preserve_native_collision)
    local snapshot = self.zoe_state_snapshot
    self.zoe_state_snapshot = nil
    if type(snapshot) ~= "table" or not self:is_valid(self.zoe) then
        return false
    end
    local restored = true
    local function apply(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    if snapshot.can_be_damaged ~= nil then
        apply(function()
            self.zoe.bCanBeDamaged = snapshot.can_be_damaged
        end)
    end
    if preserve_native_collision ~= true then
        if snapshot.actor_collision ~= nil then
            apply(function()
                self.zoe:SetActorEnableCollision(snapshot.actor_collision)
            end)
        end
        if snapshot.active_collision_movement ~= nil then
            apply(function()
                self.zoe:SetActiveCollisionMovement(
                    snapshot.active_collision_movement
                )
            end)
        end
        if snapshot.otomo_collision_profile ~= nil then
            apply(function()
                self.zoe:SetOtomoCollisionProfile(
                    snapshot.otomo_collision_profile
                )
            end)
        end
        if self:is_valid(snapshot.capsule) then
            if snapshot.capsule_profile ~= nil then
                apply(function()
                    snapshot.capsule:SetCollisionProfileName(
                        snapshot.capsule_profile,
                        true
                    )
                end)
            end
            if snapshot.capsule_collision ~= nil then
                apply(function()
                    snapshot.capsule:SetCollisionEnabled(
                        snapshot.capsule_collision
                    )
                end)
            end
        end
    end
    return restored
end

-- What would hold her in the air: ticks that stand still, no gravity, her own time slowed down.
function Landing:wake_zoe_body()
    local zoe, movement = self.zoe, self:movement_component(self.zoe)
    local repaired = {}
    local function repair(name, is_broken, fix)
        local read, broken = pcall(is_broken)
        if read and broken and pcall(fix) then
            repaired[#repaired + 1] = name
        end
    end
    local function is_low(owner, name)
        local value = tonumber(unwrap(owner[name]))
        return value ~= nil and value < 0.5
    end
    repair("actor_tick", function() return zoe:IsActorTickEnabled() ~= true end,
        function() zoe:SetActorTickEnabled(true) end)
    repair("time", function() return is_low(zoe, "CustomTimeDilation") end,
        function() zoe.CustomTimeDilation = 1.0 end)
    if self:is_valid(movement) then
        repair("movement_tick", function() return movement:IsComponentTickEnabled() ~= true end,
            function() movement:SetComponentTickEnabled(true) end)
        repair("gravity", function() return is_low(movement, "GravityScale") end,
            function() movement.GravityScale = 1.0 end)
    end
    return #repaired > 0 and table.concat(repaired, ",") or "nothing"
end

-- 하차 완료 직후. 스톡 입력으로 하차하면 네이티브 Ride 종료와 모드의 복원 사이에 조이 쪽
-- '탑승당함' 액션과 라이드가 만진 값이 살아남을 수 있고, 그러면 조이가 낙하 모드인 채 공중에
-- 박혀 마지막 조준 방향으로만 사격한다 (2026-08-17 매 하차 재현 보고). 위치·회전은 쓰지 않는다.
function Landing:normalize_zoe_dismount_physics(reason)
    local context = self:capture_shooter_operation_context()
    if not self:is_valid(self.zoe) then
        return false
    end
    local preempted = self:preempt_zoe_character_action(reason or "post_dismount_normalize")
    if not self:is_shooter_operation_context_current(context) then
        return false
    end
    local repaired = self:wake_zoe_body()
    -- 원거리 어그로 절단. 라이드 사격이 어그로시킨 원거리 표적이 하차 뒤에도 교전을 붙들지
    -- 않도록, 현재 표적이 교전 반경 밖이면 배틀 매니저·hate 에서 즉시 끊는다. 나머지 원거리
    -- 표적은 디렉터의 거리 게이트 경로가 재표적 시마다 이어서 끊는다.
    local salvo = self.root.missile_salvo_service
    local cut = false
    if type(salvo) == "table"
        and type(salvo.cut_far_target_aggro_after_dismount) == "function"
    then
        local called, value = pcall(
            salvo.cut_far_target_aggro_after_dismount, salvo, "helicopter_dismount"
        )
        cut = called and value == true
    end
    self.logger:emit("INFO", "helicopter_zoe_dismount_normalized", {
        character_action_preempted = preempted == true,
        ranged_aggro_cut = cut,
        reason = reason or "dismount",
        repaired = repaired,
    })
    self:begin_post_dismount_landing_assist(reason)
    return true
end

-- The movement mode as text: a number, or the name of the enum value.
function Landing:movement_mode(actor)
    local movement = self:movement_component(actor)
    if not self:is_valid(movement) then
        return ""
    end
    local read, mode = pcall(function() return unwrap(movement.MovementMode) end)
    return read and mode ~= nil and tostring(mode) or ""
end

-- 공중 하차 상태 요약. 낙하/비행 모드이면서 발밑에 액터가 없으면 공중이다.
function Landing:zoe_airborne_snapshot()
    local zoe = self.zoe
    if not self:is_valid(zoe) then
        return nil
    end
    local mode = self:movement_mode(zoe)
    local state = {
        airborne_mode = mode == "3" or mode == "5"
            or mode:find("Falling") ~= nil or mode:find("Flying") ~= nil,
        base_present = false,
        mode = mode,
    }
    pcall(function()
        state.base_present = self:is_valid(unwrap(zoe:GetMovementBaseActor(zoe))) == true
    end)
    local place = self:get_location(zoe)
    if place ~= nil then
        state.z = math.floor((tonumber(place.Z) or 0) + 0.5)
    end
    return state
end

-- 공중 하차 착지 보조: 같이 낙하 (2026-08-18 사용자 결정).
-- 전투 액션이 마지막으로 등록한 이동 요청은 AI 를 멈추기만 하면 얼어붙어 낙하를 계속 깎는다.
-- 그래서 먼저 취소하고, 땅에 닿을 때까지 AI 를 멈춰 둔다. 조이는 보이는 채로 플레이어와 함께
-- 떨어진다. 그래도 공중에 걸리면 플레이어가 착지한 뒤 그 옆으로 옮긴다.
local LANDING_STEP_MS = 300
-- 활공을 따라가는 낙하는 수십 초일 수 있다. 200 걸음은 1분이다.
local LANDING_STEP_LIMIT = 200

-- Whether this helper still watches this fall. A recall, a new session or another world ends it,
-- and each of them has taken care of her AI by then.
function Landing:is_landing_assist_current(assist)
    local zoe = self.root.zoe
    return self.landing_assist_active == assist
        and self.root.active == true
        and self.root.map_loading ~= true
        and self.recalled ~= true
        and assist.runtime_generation == self.root.runtime_generation
        and assist.actor_generation == self.root.actor_generation
        and assist.deployment_serial == self.root.deployment_serial
        and assist.session_serial == self.helicopter_session_serial
        and type(zoe) == "table"
        and assist.zoe_address == zoe.actor_address
end

-- Both the get-off and the end of the session ask for it; one helper is enough.
function Landing:begin_post_dismount_landing_assist(reason)
    if self.recalled == true or self.retiring == true then
        -- Zoe is put away or already back at the player's side.
        return false
    end
    if self.landing_assist_active ~= nil
        and self:is_landing_assist_current(self.landing_assist_active)
    then
        return true
    end
    local assist = {
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        falling = false,
        grounded = 0,
        reason = reason or "dismount",
        runtime_generation = self.root.runtime_generation,
        session_serial = self.helicopter_session_serial,
        steps = 0,
        stuck = 0,
        warped = false,
        zoe_address = self:address(self.zoe),
    }
    self.landing_assist_active = assist
    -- 하차 순간 바로 시작한다. 전투 청산이 늦으면 낙하가 막힌 채 몇 초를 흘려보낸다.
    self:step_landing_assist(assist)
    return self.landing_assist_active == assist
end

function Landing:step_landing_assist(assist)
    if not self:is_landing_assist_current(assist) then
        if self.landing_assist_active == assist then
            self.landing_assist_active = nil
        end
        return Result.ok(false, "assist_superseded", "landing_assist")
    end
    if self:is_zoe_knocked_out() then
        return self:finish_landing_assist(assist, "knocked_out")
    end
    assist.steps = assist.steps + 1
    local state = self:zoe_airborne_snapshot()
    if state == nil then
        return self:finish_landing_assist(assist, "zoe_absent")
    end
    if state.base_present or not state.airborne_mode then
        self:start_landing_ai()
        -- Seen twice, or she never was in the air.
        assist.grounded = assist.grounded + 1
        if assist.grounded >= 2 or not assist.falling then
            return self:finish_landing_assist(assist, "grounded", state)
        end
        return self:schedule_landing_step(assist)
    end
    assist.grounded = 0
    if assist.steps > LANDING_STEP_LIMIT then
        return self:finish_landing_assist(assist, "step_limit", state)
    end
    -- 구르기(회피 반격) 중에는 그 액션을 존중한다. 다음 걸음이 잡는다.
    local dodge = self.root.dodge_counter_service
    if type(dodge) == "table" and type(dodge.is_rolling) == "function" and dodge:is_rolling() then
        return self:schedule_landing_step(assist)
    end
    if not assist.falling then
        assist.falling = true
        self:cancel_zoe_combat(assist)
    else
        -- 0.3 초에 30cm 도 안 떨어지면 걸린 것이다. 피격 반응이 새 액션을 넣었을 수 있어
        -- 한 번 더 취소한다.
        local moved = assist.last_z == nil or state.z == nil or assist.last_z - state.z >= 30
        assist.stuck = moved and 0 or assist.stuck + 1
        assist.last_z = state.z
        if assist.stuck == 2 then
            self:cancel_zoe_combat(assist)
            if self:is_landing_assist_current(assist) then
                assist.repaired = self:drop_zoe_anew()
            end
        end
    end
    if self:is_landing_assist_current(assist) then
        self:stop_component("ai_actions", "landing")
    end
    if self:is_landing_assist_current(assist) and assist.stuck >= 4 and not assist.warped
        and self:is_player_on_ground()
    then
        assist.warped = self:put_zoe_beside_player()
    end
    return self:schedule_landing_step(assist)
end

function Landing:schedule_landing_step(assist)
    if not self:is_landing_assist_current(assist) then
        return self:step_landing_assist(assist)
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    local scheduled = self.actions:schedule(
        "zsf_landing_assist:" .. tostring(token.action_id),
        LANDING_STEP_MS,
        token,
        function() return self:step_landing_assist(assist) end
    )
    if not scheduled.ok or scheduled.value == false then
        -- Nobody would start her AI again.
        self.logger:emit("WARN", "helicopter_landing_assist_schedule_failed", {
            code = scheduled.code,
        })
        return self:finish_landing_assist(assist, "schedule_failed")
    end
    return Result.ok(true, "assist_scheduled", "landing_assist")
end

function Landing:finish_landing_assist(assist, outcome, state)
    self:start_landing_ai()
    if self.landing_assist_active == assist then
        self.landing_assist_active = nil
    end
    if assist.falling then
        self.logger:emit("INFO", "helicopter_post_dismount_landing_assist", {
            cancel_route = assist.cancel_route or "none",
            final_mode = state and state.mode or "unavailable",
            final_z = state and state.z or "unavailable",
            outcome = outcome,
            reason = assist.reason,
            repaired = assist.repaired or "nothing",
            steps = assist.steps,
            stuck = assist.stuck,
            warped = assist.warped,
        })
    end
    return Result.ok(true, "assist_" .. outcome, "landing_assist")
end

-- Cancelling a combat action can leave her weapon shooting. It is stopped before her AI goes on;
-- otherwise she would keep firing where the helicopter aimed last.
function Landing:start_landing_ai()
    local held = self.stopped_components.ai_actions
    if held ~= nil and held.holder == "landing" then
        self:quiesce_all_zoe_shooter_triggers("landing_finished")
        self:start_component("ai_actions", "landing")
    end
end

-- A new helicopter session takes over her AI, still standing, and starts it at its end.
function Landing:hand_over_landing_assist()
    self.landing_assist_active = nil
    local held = self.stopped_components.ai_actions
    if held ~= nil and held.holder == "landing" then
        held.holder = "ride"
        self:quiesce_all_zoe_shooter_triggers("landing_handed_over")
    end
end

-- What she was doing in combat: her body's action and that of her AI, with its last request to
-- move.
function Landing:cancel_zoe_combat(assist)
    self:preempt_zoe_character_action("landing_assist")
    if self:is_landing_assist_current(assist) then
        local _, route = self:dispatch_zoe_ai_all_cancel()
        assist.cancel_route = route
    end
end

-- As if she had just stepped off an edge: without ground under her the game starts a new fall.
function Landing:drop_zoe_anew()
    local repaired = self:wake_zoe_body()
    pcall(function()
        local movement = self:movement_component(self.zoe)
        movement:StopMovementImmediately()
        movement:SetMovementMode(1, 0)
    end)
    return repaired
end

function Landing:is_player_on_ground()
    local mode = self:movement_mode(self.player)
    return mode == "1" or mode:find("Walking") ~= nil
end

function Landing:put_zoe_beside_player()
    local place = self:get_location(self.player)
    local rotation = self:get_rotation(self.zoe)
    if place == nil or rotation == nil then
        return false
    end
    return self:teleport(self.zoe, {
        X = (tonumber(place.X) or 0) + 200.0,
        Y = place.Y,
        Z = place.Z,
    }, rotation) == true
end

function Landing:restore_native_zoe_dismount_collision()
    if not self:is_valid(self.zoe) then
        return false
    end
    -- GetOffFromPal decides Zoe's position and movement mode. Only reapply the
    -- stock deployed-Pal collision profile; never teleport her or force a Lua
    -- falling mode, both of which can place the capsule below the floor.
    local utility = self:pal_utility_default()
    local profile_applied = false
    if self:is_valid(utility) then
        profile_applied = select(1, reflected_call(
            utility,
            "SetOtomoCollisionProfile",
            self.zoe
        ))
    end
    local collision_active = pcall(function()
        self.zoe:SetActorEnableCollision(true)
        self.zoe:SetActiveCollisionMovement(true)
    end)
    self.logger:emit(
        profile_applied and collision_active and "INFO" or "WARN",
        "helicopter_native_zoe_dismount_collision_restored",
        {
            active_collision = collision_active,
            stock_profile = profile_applied,
        }
    )
    return profile_applied and collision_active
end

return Landing
