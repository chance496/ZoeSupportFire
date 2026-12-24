-- AI actions, damage reactions and montages that must not interrupt a ride.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local STATES = Constants.STATES
local log_enabled, reflected_call = Support.log_enabled, Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local Reactions = {}

local AI_DAMAGE_REACTION_PACKAGE =
    "/Game/Pal/Blueprint/Component/DamageReaction/BP_AIADamageReaction"
local AI_DAMAGE_REACTION_HOOK = {
    key = "zsf_helicopter_ai_damage_reaction",
    path = AI_DAMAGE_REACTION_PACKAGE
        .. ".BP_AIADamageReaction_C:OnDamageReaction",
}
local ACTION_COMPONENT_CLASS =
    "/Script/Pal.PalActionComponent"
local AI_ACTION_COMPONENT_CLASS =
    "/Script/Pal.PalAIActionComponent"
local DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalDamageReactionComponent"
local AI_DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalAIDamageReactionComponent"
local MOUNTED_DAMAGE_REACTION_FLAG = "ZSFHelicopterMounted"

-- 네이티브 액션 게이트(DLL 브리지)가 조이 캐릭터 ActionComponent 로의
-- PlayAction 을 컨텍스트별로 거부하는 대상. 탑승 중에는 전투 AI 의 사이드
-- 스텝(피격 시 옆으로 미끄러지는 루트모션 = '지멋대로 이동'·경직)을,
-- 지상 런처 단계에는 총 든 채 근접(휘두르며 발사)을 원천 차단한다. 큐에
-- 막 들어간 그 액션만 제거하며 실행 중 액션은 건드리지 않는다.
local ACTION_GATE_MOUNTED_CLASS_PATHS = {
    "/Game/Pal/Blueprint/Action/NPC/BP_NPCActionStep_Left."
        .. "BP_NPCActionStep_Left_C",
    "/Game/Pal/Blueprint/Action/NPC/BP_NPCActionStep_Right."
        .. "BP_NPCActionStep_Right_C",
}

local ACTION_GATE_LAUNCHER_CLASS_PATHS = {
    "/Game/Pal/Blueprint/Action/NPC/BP_Action_NPC_MeleeAttackWithGun."
        .. "BP_Action_NPC_MeleeAttackWithGun_C",
    "/Game/Pal/Blueprint/Action/NPC/BP_Action_NPC_MeleeAttack."
        .. "BP_Action_NPC_MeleeAttack_C",
}

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

-- 네이티브 액션 게이트 정책. DLL 브리지가 250ms 마다 context 를, 조이
-- 컴포넌트의 PlayAction 마다 blocks 를 묻는다. 정책(어느 클래스를 언제
-- 막을지)은 Lua 가 소유하고 브리지는 집행만 한다. 콜백이 없으면(구
-- 브리지) 게이트는 무동작이라 하위 호환이다.
function Reactions:resolve_action_gate_class_address(path)
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(path)
    end
    local found = self.ue:static_find(path)
    if not found.ok or not self:is_valid(found.value) then
        return nil
    end
    local address = self.ue:address(found.value)
    if not address.ok then
        return nil
    end
    return address.value
end

function Reactions:ensure_action_gate_classes()
    if type(self.action_gate_classes) == "table" then
        return self.action_gate_classes
    end
    local mounted = {}
    local launcher = {}
    local ready = false
    local ordered = {}
    for index, path in ipairs(ACTION_GATE_MOUNTED_CLASS_PATHS) do
        local address = self:resolve_action_gate_class_address(path)
        ordered[index] = tonumber(address) or 0
        if address ~= nil then
            mounted[address] = true
            ready = true
        end
    end
    for index, path in ipairs(ACTION_GATE_LAUNCHER_CLASS_PATHS) do
        local address = self:resolve_action_gate_class_address(path)
        ordered[#ACTION_GATE_MOUNTED_CLASS_PATHS + index] =
            tonumber(address) or 0
        if address ~= nil then
            launcher[address] = true
            ready = true
        end
    end
    self.action_gate_classes = {
        mounted = mounted,
        launcher = launcher,
        ready = ready,
        -- 브리지 pull 이 쓰는 고정 슬롯: [1]=스텝L, [2]=스텝R,
        -- [3]=총든근접, [4]=맨손근접 (경로 배열 순서 그대로).
        ordered = ordered,
    }
    if ready and self.action_gate_classes_logged ~= true then
        self.action_gate_classes_logged = true
        self.logger:emit("INFO", "helicopter_action_gate_classes_resolved", {
            launcher_count = self:count_keys(launcher),
            mounted_count = self:count_keys(mounted),
        })
    end
    return self.action_gate_classes
end

function Reactions:count_keys(map)
    local count = 0
    for _ in pairs(map) do
        count = count + 1
    end
    return count
end

-- 게이트가 관장하는 컨텍스트는 탑승(MOUNTED) 하나다. E1' 이후 런처
-- 장착 단계가 존재하지 않으므로 지상 살보 중 게이트를 켤 이유도 없다.
-- 브리지 ABI 의 launcher 슬롯은 유지하되 항상 false 를 보낸다.
function Reactions:action_gate_state()
    local mounted = self.active == true
        and self.state == STATES.MOUNTED
    local actor = nil
    if mounted and self:is_valid(self.zoe) then
        actor = self.zoe
    end
    return mounted, false, actor
end

-- 브리지가 pull 마다 전달하는 누적 게이트 텔레메트리. 제거·퍼지·클래스
-- 일치가 오르거나 게이트 컴포넌트 목격이 처음 생길 때만 한 줄 남긴다 —
-- 게이트가 실제로 일하는지, 그리고 근접 액션이 어느 경로(PlayAction 훅
-- vs 승격 퍼지)로 들어오는지를 수치로 증명한다 (run12: 게이트 활성인데
-- 제거 0 = PlayAction 훅이 전투 push 를 못 보는 문제의 판별 장치).
function Reactions:note_action_gate_stats(
    removals,
    purges,
    hits,
    matches
)
    local last = self.action_gate_stats_reported
    if type(last) ~= "table" then
        last = { removals = 0, purges = 0, hits = 0, matches = 0 }
        self.action_gate_stats_reported = last
    end
    local next_values = {
        removals = tonumber(removals) or 0,
        purges = tonumber(purges) or 0,
        hits = tonumber(hits) or 0,
        matches = tonumber(matches) or 0,
    }
    local report = next_values.removals > last.removals
        or next_values.purges > last.purges
        or next_values.matches > last.matches
        or (next_values.hits > 0 and last.hits == 0)
    if not report then
        return
    end
    self.logger:emit("INFO", "helicopter_action_gate_stats", {
        blocked_class_matches = next_values.matches,
        gated_play_actions = next_values.hits,
        play_action_removals = next_values.removals,
        promotion_purges = next_values.purges,
    })
    last.removals = math.max(last.removals, next_values.removals)
    last.purges = math.max(last.purges, next_values.purges)
    last.hits = math.max(last.hits, next_values.hits)
    last.matches = math.max(last.matches, next_values.matches)
end

-- 브리지 pull (ABI v2). 8값을 돌려준다: active, 조이 캐릭터 액션 컴포넌트
-- 주소, mounted, launcher, 차단 클래스 주소 4개(스텝L·스텝R·근접 2종,
-- 미해결 슬롯은 0). 훅은 이 캐시된 정수만 비교하고 Lua 를 재진입하지
-- 않는다 — 재진입이 크래시의 원인이었다 (2026-08-18).
function Reactions:action_gate_context(removals, purges, hits, matches)
    self:note_action_gate_stats(removals, purges, hits, matches)
    local mounted, launcher, actor = self:action_gate_state()
    if (not mounted and not launcher) or not self:is_valid(actor) then
        return false, 0, false, false, 0, 0, 0, 0
    end
    local component = self.ue:method_object(actor, "GetActionComponent")
    if not component.ok or not self:is_valid(component.value) then
        return false, 0, false, false, 0, 0, 0, 0
    end
    local address = tonumber(self.ue:address(component.value).value)
    if address == nil then
        return false, 0, false, false, 0, 0, 0, 0
    end
    local classes = self:ensure_action_gate_classes()
    local ordered = classes.ordered or {}
    return true,
        address,
        mounted == true,
        launcher == true,
        ordered[1] or 0,
        ordered[2] or 0,
        ordered[3] or 0,
        ordered[4] or 0
end

function Reactions:zoe_action_component()
    if not self:is_valid(self.zoe) then
        return nil
    end
    local component = self.ue:method_object(
        self.zoe,
        "GetActionComponent"
    )
    if component.ok and self:is_valid(component.value) then
        return component.value
    end
    component = self:get_property(self.zoe, "ActionComponent")
    if self:is_valid(component) then
        return component
    end
    return self:get_component(self.zoe, ACTION_COMPONENT_CLASS)
end

-- A side-step or weapon-use action started during the helicopter approach can
-- outlive native Ride and keep the character movement owner locked until that
-- action's own timeout. End the exact character action immediately before
-- boarding; this is separate from the controller ActionsComp Tick lease.
function Reactions:preempt_zoe_character_action(reason)
    local context = self:capture_shooter_operation_context()
    local component = self:zoe_action_component()
    if not self:is_valid(component) then
        self.logger:emit("WARN", "helicopter_zoe_action_component_unavailable", {
            phase = reason or "unspecified",
        })
        return false
    end

    local empty = self.ue:method(
        component,
        "ActionIsEmpty",
        exact_boolean
    )
    if empty.ok and empty.value == true then
        return true
    end
    -- CancelAllAction may destroy the action and its character with it. So
    -- only the text about it is kept.
    local description = {}
    if log_enabled(self.logger, "INFO") then
        local action = self.ue:method_object(component, "GetCurrentAction")
        description = action.ok and self.ue:describe_object(action.value) or {}
    end
    local cancelled = self.ue:method(component, "CancelAllAction", nil)
    if not self:is_shooter_operation_context_current(context) then return false end
    local verified = self.ue:method(
        component,
        "ActionIsEmpty",
        exact_boolean
    )
    local preempted = cancelled.ok
        and verified.ok and verified.value == true
    if not self:is_shooter_operation_context_current(context) then return false end
    if preempted then
        if log_enabled(self.logger, "INFO") then
            self.logger:emit(
                "INFO",
                "helicopter_zoe_character_action_preempted",
                {
                    phase = reason or "unspecified",
                    previous_action_address =
                        description.address or "unavailable",
                    previous_action_class =
                        description.class or "unavailable",
                    previous_action_full_name =
                        description.full_name or "unavailable",
                    verification = "ACTION_COMPONENT_EMPTY",
                }
            )
        end
        return true
    end

    self.logger:emit("ERROR", "helicopter_zoe_character_action_preempt_failed", {
        cancel_code = cancelled.code,
        empty_code = empty.code,
        phase = reason or "unspecified",
        verification_code = verified.code,
        verification_value = reflected_value_text(verified.value),
    })
    return false
end

-- DamageInfo reaction bytes are already filtered by the native bridge. These
-- component-level flags close the remaining character-movement/down reaction
-- routes that can revoke or stall Ride after the stock damage handler begins.
function Reactions:acquire_mounted_damage_reaction_lease(movement)
    if type(self.mounted_damage_reaction_lease) == "table" then
        return true
    end
    movement = self:is_valid(movement) and movement
        or self:movement_component(self.zoe)
    if not self:is_valid(movement) then
        return false
    end

    local flag = self.ue:fname(MOUNTED_DAMAGE_REACTION_FLAG)
    local blow = flag.ok and self.ue:method(
        movement,
        "SetBlowVelocityDisableFlag",
        nil,
        flag.value,
        true
    ) or flag
    local lean = flag.ok and self.ue:method(
        movement,
        "SetLeanBackDisableFlag",
        nil,
        flag.value,
        true
    ) or flag
    local reaction = self:get_component(
        self.zoe,
        DAMAGE_REACTION_COMPONENT_CLASS
    )
    local large_down_original = nil
    local large_down_owned = false
    if self:is_valid(reaction) then
        local read_ok, current = pcall(function()
            return unwrap(reaction.DisableLargeDown)
        end)
        if read_ok and type(current) == "boolean" then
            large_down_original = current
            if current ~= true then
                local written = pcall(function()
                    reaction.DisableLargeDown = true
                end)
                local verified_ok, verified = pcall(function()
                    return unwrap(reaction.DisableLargeDown)
                end)
                large_down_owned = written and verified_ok
                    and verified == true
            end
        end
    end

    -- 컨트롤러 쪽 AI 피격 반응 컴포넌트의 IsIgnoreDamageRolling. 스톡
    -- OnEachDamage 의 확률 플린치("damage rolling" 주사위)를 데이터
    -- 수준에서 잠그는 스위치 후보다. 탑승 확정 동안만 true 로 빌리고,
    -- 원래 true 였다면 소유하지 않는다. 효과는 다음 실게임의
    -- mounted_hit_reaction_observed 발화 여부가 판정한다.
    local ai_reaction = nil
    local ignore_rolling_original = nil
    local ignore_rolling_owned = false
    pcall(function()
        local controller = unwrap(self.zoe:GetController())
        if not self:is_valid(controller) then
            return
        end
        ai_reaction = self:get_component(
            controller,
            AI_DAMAGE_REACTION_COMPONENT_CLASS
        )
        if not self:is_valid(ai_reaction) then
            ai_reaction = nil
            return
        end
        local read_ok, current = pcall(function()
            return unwrap(ai_reaction.IsIgnoreDamageRolling)
        end)
        if not read_ok or type(current) ~= "boolean" then
            return
        end
        ignore_rolling_original = current
        if current ~= true then
            local written = pcall(function()
                ai_reaction.IsIgnoreDamageRolling = true
            end)
            local verified_ok, verified = pcall(function()
                return unwrap(ai_reaction.IsIgnoreDamageRolling)
            end)
            ignore_rolling_owned = written and verified_ok
                and verified == true
        else
            -- 이미 true 인데 살보 보호 창도 잡고 있지 않다면 과거에 샌
            -- 고아 값이다(2026-08-20: 고아 true 가 "외부 소유"로 오인돼
            -- 영영 복원되지 않아 회피가 전멸했다). 소유권을 회수해 이번
            -- 하차 복원이 false 로 되돌리게 한다.
            local salvo = self.root.missile_salvo_service
            if salvo == nil or salvo.protection == nil then
                ignore_rolling_original = false
                ignore_rolling_owned = true
            end
        end
    end)

    -- 탑승 피격 반응 상세 로그 예산 (탑승당 처음 몇 회만 상세 기록).
    self.mounted_hit_log_budget = 6
    -- 지도 아이콘 훅이 초기 설치에 실패했다면 탑승 확정 시 재시도한다.
    if self.map_icon_hook_installed ~= true then
        self:ensure_map_icon_hook()
    end

    local lease = {
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self:session_deployment(),
        zoe_address = self:address(self.zoe),
        movement = movement,
        movement_address = self:address(movement),
        flag = flag.ok and flag.value or nil,
        blow_owned = blow.ok == true,
        lean_owned = lean.ok == true,
        reaction = reaction,
        reaction_address = self:address(reaction),
        large_down_original = large_down_original,
        large_down_owned = large_down_owned,
        ai_reaction = ai_reaction,
        ai_reaction_address = self:address(ai_reaction),
        ignore_rolling_original = ignore_rolling_original,
        ignore_rolling_owned = ignore_rolling_owned,
    }
    self.mounted_damage_reaction_lease = lease
    local acquired = lease.blow_owned and lease.lean_owned
        and (large_down_original == true or large_down_owned)
    self.logger:emit(acquired and "INFO" or "WARN",
        "helicopter_mounted_damage_reaction_lease_acquired", {
            blow_velocity_disabled = lease.blow_owned,
            damage_reaction_address = lease.reaction_address
                or "unavailable",
            ignore_damage_rolling = ignore_rolling_original == true
                or ignore_rolling_owned,
            large_down_disabled = large_down_original == true
                or large_down_owned,
            lean_back_disabled = lease.lean_owned,
            movement_address = lease.movement_address or "unavailable",
        })
    return acquired
end

function Reactions:restore_mounted_damage_reaction_lease(reason)
    local lease = self.mounted_damage_reaction_lease
    if type(lease) ~= "table" then
        return true
    end
    local same_context = lease.runtime_generation
            == self.root.runtime_generation
        and lease.actor_generation == self.root.actor_generation
        and lease.deployment_serial == self:session_deployment()
        and lease.zoe_address == self:address(self.zoe)
    local movement = lease.movement
    local movement_current = same_context
        and self:is_valid(movement)
        and lease.movement_address == self:address(movement)
    local restored = true
    if movement_current and lease.flag ~= nil then
        if lease.blow_owned then
            local result = self.ue:method(
                movement,
                "SetBlowVelocityDisableFlag",
                nil,
                lease.flag,
                false
            )
            restored = result.ok and restored
        end
        if lease.lean_owned then
            local result = self.ue:method(
                movement,
                "SetLeanBackDisableFlag",
                nil,
                lease.flag,
                false
            )
            restored = result.ok and restored
        end
    elseif same_context and (lease.blow_owned or lease.lean_owned) then
        restored = false
    end

    local reaction = lease.reaction
    local reaction_current = same_context
        and self:is_valid(reaction)
        and lease.reaction_address == self:address(reaction)
    if lease.large_down_owned and reaction_current then
        local read_ok, current = pcall(function()
            return unwrap(reaction.DisableLargeDown)
        end)
        if read_ok and current == true then
            local written = pcall(function()
                reaction.DisableLargeDown = lease.large_down_original
            end)
            local verified_ok, verified = pcall(function()
                return unwrap(reaction.DisableLargeDown)
            end)
            restored = written and verified_ok
                and verified == lease.large_down_original and restored
        elseif not read_ok then
            restored = false
        end
    elseif lease.large_down_owned and same_context then
        restored = false
    end

    local ai_reaction = lease.ai_reaction
    local ai_reaction_current = same_context
        and self:is_valid(ai_reaction)
        and lease.ai_reaction_address == self:address(ai_reaction)
    if lease.ignore_rolling_owned and ai_reaction_current then
        local read_ok, current = pcall(function()
            return unwrap(ai_reaction.IsIgnoreDamageRolling)
        end)
        if read_ok and current == true then
            local written = pcall(function()
                ai_reaction.IsIgnoreDamageRolling =
                    lease.ignore_rolling_original
            end)
            local verified_ok, verified = pcall(function()
                return unwrap(ai_reaction.IsIgnoreDamageRolling)
            end)
            restored = written and verified_ok
                and verified == lease.ignore_rolling_original and restored
        elseif not read_ok then
            restored = false
        end
    elseif lease.ignore_rolling_owned and same_context then
        restored = false
    end

    if restored or not same_context then
        self.mounted_damage_reaction_lease = nil
        self.logger:emit("INFO", "helicopter_mounted_damage_reaction_restored", {
            reason = reason or "unspecified",
            same_context = same_context,
        })
        return true
    end

    self.logger:emit("ERROR", "helicopter_mounted_damage_reaction_restore_failed", {
        reason = reason or "unspecified",
        same_context = same_context,
    })
    return false
end

-- Native Ride owns player input, movement and mounted shooting. Zoe's normal
-- PalAIActionComponent still retains its follow/combat/path-action tree unless
-- it is explicitly paused, even though that tree has no authority while the
-- player is riding. Lease only the component Tick after Ride accepts the
-- player; do not deactivate or replace the controller itself.
function Reactions:zoe_ai_action_component(controller)
    if not self:is_valid(controller) then
        return nil, "controller_invalid"
    end

    -- Some controller builds expose a reflected accessor, but the current
    -- BP_MonsterAIController_Otomo instance exposes only its inherited
    -- ActionsComp property. Prefer the accessor when present and then fall
    -- back to the actual cooked property before doing a class lookup.
    local called, component = reflected_call(
        controller,
        "GetAIActionComponent"
    )
    component = unwrap(component)
    if called and self:is_valid(component) then
        return component, "GetAIActionComponent"
    end

    local property_ok, property_component = pcall(function()
        return unwrap(controller.ActionsComp)
    end)
    if property_ok and self:is_valid(property_component) then
        return property_component, "ActionsComp"
    end

    local class_component = self:get_component(
        controller,
        AI_ACTION_COMPONENT_CLASS
    )
    if self:is_valid(class_component) then
        return class_component, "GetComponentByClass"
    end
    return nil, "unavailable"
end

-- 조이 AI 액션(피격 반응·전투)을 스톡 취소 API 로 끊는다. 두 AllCancel
-- 함수 모두 Instigator(ObjectProperty) 인자를 요구한다 — 인자 없이 부르면
-- 매 호출이 예외로 끝나 2026-08-18 세 하차 전부 combat_cancelled=false 로
-- 남았고, 전투 중 공중 하차의 낙하 정체와 워프 폴백(사용자 관찰 "그냥
-- 워프 된 것 같다")의 직접 원인이었다. 조이 자신을 instigator 로 넘긴다.
-- 반환: ok(boolean), route(성공 함수명 또는 실패 지점).
function Reactions:dispatch_zoe_ai_all_cancel(component)
    local context = self:capture_shooter_operation_context()
    if not self:is_valid(component) then
        local controller_ok, controller = pcall(function()
            return unwrap(self.zoe:GetController())
        end)
        if not controller_ok then
            return false, "controller_unavailable"
        end
        component = self:zoe_ai_action_component(controller)
        if not self:is_valid(component) then
            return false, "ai_component_unavailable"
        end
    end
    local zoe = self.zoe
    if not self:is_valid(zoe) then
        return false, "zoe_unavailable"
    end
    -- 고아 틱 방지(0.8.32): 경성 리액션이 꺼둔 ActionsComp 틱은 리액션
    -- 종료가 다시 켠다 - AllCancel 이 그 리액션을 죽이면 복구 주인이
    -- 사라져 조준·회전이 동결된다. 소유자를 죽인 쪽이 복구 의무를
    -- 승계한다.
    local function reenable_orphaned_tick()
        if not self:is_shooter_operation_context_current(context) then return end
        -- 탑승이나 낙하 보조가 멈춰 둔 것이면 그쪽이 다시 켠다.
        if self:is_component_stopped("ai_actions") then return end
        pcall(function()
            if unwrap(component:IsComponentTickEnabled()) == false then
                component:SetComponentTickEnabled(true)
                if not self:is_shooter_operation_context_current(context) then return end
                self.logger:emit("INFO", "zoe_ai_tick_reenabled", {
                    reenabled =
                        unwrap(component:IsComponentTickEnabled()) == true,
                    route = "helicopter_all_cancel_successor_duty",
                })
            end
        end)
    end
    local cancelled = pcall(function()
        component:AllCancelAction_Logic_HardScript_Reaction(zoe)
    end)
    if not self:is_shooter_operation_context_current(context) then
        return false, "lifetime_retired"
    end
    if cancelled then
        reenable_orphaned_tick()
        if not self:is_shooter_operation_context_current(context) then
            return false, "lifetime_retired"
        end
        return true, "AllCancelAction_Logic_HardScript_Reaction"
    end
    cancelled = pcall(function()
        component:AllCancelActionPriorThanSoftScript(zoe)
    end)
    if not self:is_shooter_operation_context_current(context) then
        return false, "lifetime_retired"
    end
    if cancelled then
        reenable_orphaned_tick()
        if not self:is_shooter_operation_context_current(context) then
            return false, "lifetime_retired"
        end
        return true, "AllCancelActionPriorThanSoftScript"
    end
    return false, "dispatch_failed"
end

-- 스톡 피격 반응이 밀어 넣는 AI 반응 액션들. 탑승 중 이 클래스가 현재
-- 액션으로 관찰되면 침입자다(정상 탑승은 얼어붙은 Combat_Standard 또는
-- 없음). 이 집합 밖의 액션은 취소하지 않는다.
local MOUNTED_REACTION_AI_ACTION_CLASSES = {
    BP_AIAction_Damage_C = true,
    BP_AIAction_BlowAway_C = true,
    BP_AIAction_DodgeStep_C = true,
    BP_AIAction_Stun_C = true,
    BP_AIAction_HumanStun_C = true,
    BP_AIAction_LargeDown_C = true,
}

-- 탑승 피격 반응 청소. 스톡 BP_AIADamageReaction 의 OnEachDamage 는 blow
-- 플래그와 무관하게 확률 플린치(BP_AIAction_Damage)·사이드 스텝을 밀어
-- 넣는다 (2026-08-18 스톡 그래프 해석: RandomFloatInRange + HasSideStep,
-- 기존 플래그 억제·브리지 zero 는 이 경로를 막지 못함). 탑승 중에는
-- ActionsComp 틱이 정지돼 들어온 반응 액션이 스스로 끝나지 못하고 이동
-- 요청을 쥔 채 남는다 — 피격 시 조작 불능의 유력 메커니즘. 피격 직후
-- 0ms 예약으로 현재 액션을 읽고, 반응 클래스일 때만 스톡 취소 API 로
-- 끊는다. 관찰된 클래스는 탑승당 처음 몇 회만 상세 로그로 남겨 다음
-- 실게임 로그가 메커니즘을 확정하게 한다.
function Reactions:cancel_mounted_hit_reaction_actions()
    if not self.active
        or self.state ~= STATES.MOUNTED
    then
        return Result.ok(false, "mounted_hit_cancel_not_mounted",
            "mounted_hit_cancel")
    end
    local ai_component = nil
    local ai_action_class = nil
    pcall(function()
        local held = self.stopped_components.ai_actions
        if held ~= nil and self:is_valid(held.component) then
            ai_component = held.component
        else
            local controller = unwrap(self.zoe:GetController())
            ai_component = self:zoe_ai_action_component(controller)
        end
        if not self:is_valid(ai_component) then
            return
        end
        local called, current = reflected_call(
            ai_component,
            "GetCurrentAction_BP"
        )
        current = unwrap(current)
        if called and self:is_valid(current) then
            ai_action_class = self.ue:describe_object(current).class
        end
    end)
    local character_action_class = nil
    pcall(function()
        local component = self:zoe_action_component()
        local current = self.ue:method_object(component, "GetCurrentAction")
        if current.ok and self:is_valid(current.value) then
            character_action_class =
                self.ue:describe_object(current.value).class
        end
    end)
    -- describe_object().class 는 "BlueprintGeneratedClass /Game/...().._C"
    -- 풀네임이다. 집합 매칭은 꼬리 식별자로 한다.
    local ai_action_short = ai_action_class ~= nil
        and tostring(ai_action_class):match("([%w_]+)%s*$") or nil
    local ai_intruder = ai_action_short ~= nil
        and MOUNTED_REACTION_AI_ACTION_CLASSES[ai_action_short] == true
    local cancelled_ai = false
    local cancel_route = "not_needed"
    if ai_intruder then
        cancelled_ai, cancel_route =
            self:dispatch_zoe_ai_all_cancel(ai_component)
    end
    local preempted = false
    if character_action_class ~= nil then
        preempted = self:preempt_zoe_character_action(
            "mounted_hit_reaction"
        ) == true
    end
    -- 탑승 계약 재확립. 피격 처리 도중 조이의 이동 모드가 낙하(3)로
    -- 떨어진 표본이 실측됐다 (2026-08-18: 탑승 중 mode=3 두 건, 그 탑승은
    -- native_ride_lost 로 끝남). 탑승 중 조이의 이동 모드는 정의상
    -- 비행(5)이다. 낙하로 떨어져 있으면 즉시 비행으로 되돌려, 피격당
    -- 조작 공백(경직 체감)과 라이드 소실로의 진행을 막는다. 위치·회전·
    -- 속도는 건드리지 않는다.
    local mode_reasserted = false
    local movement_mode = "unavailable"
    local speed = "unavailable"
    pcall(function()
        local movement = self:movement_component(self.zoe)
        if not self:is_valid(movement) then
            return
        end
        movement_mode = tostring(unwrap(movement.MovementMode))
        local velocity = unwrap(self.zoe:GetVelocity())
        if velocity ~= nil then
            local x = tonumber(velocity.X) or 0
            local y = tonumber(velocity.Y) or 0
            local z = tonumber(velocity.Z) or 0
            speed = math.floor(math.sqrt(x * x + y * y + z * z) + 0.5)
        end
        if movement_mode == "3" then
            movement:SetMovementMode(5, 0)
            local verified = tostring(unwrap(movement.MovementMode))
            mode_reasserted = verified == "5"
        end
    end)
    local budget = self.mounted_hit_log_budget or 0
    if budget > 0 then
        -- 액션 침입이 없는 피격도 기록한다. 2026-08-18 실게임에서 피격
        -- 대부분이 양쪽 슬롯 빈 상태였는데도 경직이 체감됐다 — 액션이
        -- 아닌 층(이동 모드·속도·시간 배율)을 같은 순간에 찍어 다음
        -- 로그가 경직의 실체를 판정하게 한다.
        self.mounted_hit_log_budget = budget - 1
        local dilation = "unavailable"
        pcall(function()
            dilation = tostring(unwrap(self.zoe.CustomTimeDilation))
        end)
        self.logger:emit("INFO",
            "helicopter_mounted_hit_reaction_observed", {
                ai_action = ai_action_class or "none",
                ai_cancel_route = cancel_route,
                ai_cancelled = cancelled_ai,
                ai_intruder = ai_intruder,
                character_action = character_action_class or "none",
                character_preempted = preempted,
                mode_reasserted = mode_reasserted,
                movement_mode = movement_mode,
                speed = speed,
                time_dilation = dilation,
            })
    end
    return Result.ok(true, "mounted_hit_cancel_complete",
        "mounted_hit_cancel")
end

-- 훅 안에서는 게임플레이 호출을 하지 않는다. 피격 훅이 이 0ms 예약만
-- 남기고, 실제 청소·계측은 다음 틱 경계에서 돈다. schedule_unique 라
-- 같은 틱의 연속 피격은 한 번의 청소로 합쳐진다.
function Reactions:schedule_mounted_hit_reaction_cancel()
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
        or type(self.root.make_actor_token) ~= "function"
    then
        return
    end
    local service = self
    self.root.actions:schedule_unique(
        "zsf_mounted_hit_reaction_cancel",
        0,
        self.root:make_actor_token(self.root:next_action_id()),
        function()
            return service:cancel_mounted_hit_reaction_actions()
        end
    )
    -- 2차 실행(0.8.19): 래그돌(Bp_Action_AliveRagdollTimer)은 피격
    -- 직후가 아니라 물리 임계 뒤 늦게 시작해 0ms 청소를 비껴갔고,
    -- 그대로 native_ride_lost(강제 하차)로 이어졌다(2026-08-22 23:38
    -- 실측: 0ms 시점 액션 none → 인구조사에 래그돌 → 하차). 300ms
    -- 재실행이 늦은 침입자를 절단한다.
    self.root.actions:schedule_unique(
        "zsf_mounted_hit_reaction_cancel_late",
        300,
        self.root:make_actor_token(self.root:next_action_id()),
        function()
            return service:cancel_mounted_hit_reaction_actions()
        end
    )
end

function Reactions:mounted_damage_reaction_pawn(component)
    if not self:is_valid(component) then
        return nil
    end
    local pawn = self.ue:method_object(component, "GetSelfPawn")
    if pawn.ok and self:is_valid(pawn.value) then
        return pawn.value
    end
    local owner = self.ue:method_object(component, "GetOwner")
    if not owner.ok or not self:is_valid(owner.value) then
        return nil
    end
    local controlled = self.ue:method_object(owner.value, "K2_GetPawn")
    return controlled.ok and self:is_valid(controlled.value)
        and controlled.value or nil
end

-- The stock AI damage component receives a by-value reaction description
-- after HP processing. Even with BlowVelocity/LeanBack disabled, its Blueprint
-- can still push BP_AIAction_BlowAway_C directly from this delegate and stall
-- native Ride. Clear only that exact mounted Zoe reaction description before
-- the Blueprint chooses an AI action; no combat action is cancelled and all
-- ordinary damage, HP and non-mounted reactions remain stock.
-- 세션 스코프 훅 수명. 피격마다 발화하는 훅을 지상에서 상시 유지하면
-- UE4SS 훅 디스패처의 상류 경합(#1372) 표면이 된다. 세션 시작에 설치,
-- ABSENT 복귀에 해제한다.
function Reactions:ensure_mounted_damage_reaction_hook()
    if self.mounted_damage_reaction_hook_installed == true then
        return true
    end
    -- This stock Blueprint is normally already loaded with Zoe's AI
    -- controller. Loading it here is read-only and makes the optional hook
    -- deterministic on worlds where no other Pal has taken damage yet.
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(
            AI_DAMAGE_REACTION_PACKAGE .. ".BP_AIADamageReaction"
        )
    end
    local reaction_hook = self.hooks:register_hook(
        AI_DAMAGE_REACTION_HOOK.key,
        AI_DAMAGE_REACTION_HOOK.path,
        function(...)
            return self:on_mounted_damage_reaction(...)
        end,
        nil
    )
    self.mounted_damage_reaction_hook_installed = reaction_hook.ok == true
    if not reaction_hook.ok then
        self.root.helicopter.mounted_damage_reaction_hook_failures =
            self.root.helicopter.mounted_damage_reaction_hook_failures + 1
        self.logger:result(
            "WARN",
            "helicopter_damage_reaction_hook_unavailable",
            reaction_hook,
            { gameplay_continues = true }
        )
    end
    return self.mounted_damage_reaction_hook_installed
end

function Reactions:release_mounted_damage_reaction_hook(reason)
    if self.mounted_damage_reaction_hook_installed ~= true then
        return
    end
    self.mounted_damage_reaction_hook_installed = false
    self.hooks:unregister(
        AI_DAMAGE_REACTION_HOOK.key,
        reason or "helicopter_session_ended"
    )
end

function Reactions:on_mounted_damage_reaction(
    context_parameter,
    reaction_info_parameter
)
    if not self.active or self.state ~= STATES.MOUNTED then
        return nil
    end
    local component = unwrap(context_parameter)
    local pawn = self:mounted_damage_reaction_pawn(component)
    if not self:is_same(pawn, self.zoe) then
        return nil
    end

    self.root.helicopter.mounted_damage_reaction_hook_events =
        self.root.helicopter.mounted_damage_reaction_hook_events + 1
    local reaction_info = unwrap(reaction_info_parameter)
    if reaction_info == nil then
        self.root.helicopter.mounted_damage_reaction_hook_failures =
            self.root.helicopter.mounted_damage_reaction_hook_failures + 1
        return nil
    end

    local original = {}
    local written, write_error = pcall(function()
        original.is_blow = unwrap(reaction_info.IsBlow)
        original.is_large_down = unwrap(reaction_info.IsLargeDown)
        original.is_lean_back = unwrap(reaction_info.IsLeanBackAnime)
        original.is_stun = unwrap(reaction_info.IsStan)
        reaction_info.IsBlow = false
        reaction_info.IsLargeDown = false
        reaction_info.IsLeanBackAnime = false
        reaction_info.IsStan = false
        local velocity = unwrap(reaction_info.BlowVelocity)
        if velocity ~= nil then
            velocity.X = 0.0
            velocity.Y = 0.0
            velocity.Z = 0.0
        end

        -- Hook parameters expose set() on current UE4SS builds. Struct field
        -- writes already target the parameter storage; the explicit set keeps
        -- compatibility with builds that return a temporary struct wrapper.
        local setter = reaction_info_parameter
            and reaction_info_parameter.set or nil
        if type(setter) == "function" then
            reaction_info_parameter:set(reaction_info)
        end
    end)
    local verified_ok, verified = pcall(function()
        return unwrap(reaction_info.IsBlow) == false
            and unwrap(reaction_info.IsLargeDown) == false
            and unwrap(reaction_info.IsLeanBackAnime) == false
            and unwrap(reaction_info.IsStan) == false
    end)
    if not written or not verified_ok or verified ~= true then
        self.root.helicopter.mounted_damage_reaction_hook_failures =
            self.root.helicopter.mounted_damage_reaction_hook_failures + 1
        self.logger:emit("WARN",
            "helicopter_mounted_damage_reaction_hook_failed", {
                error = reflected_value_text(write_error),
                reaction_component = self:address(component)
                    or "unavailable",
            })
        return nil
    end

    self.root.helicopter.mounted_damage_reaction_hook_suppressions =
        self.root.helicopter.mounted_damage_reaction_hook_suppressions + 1
    self.logger:emit("INFO",
        "helicopter_mounted_damage_reaction_suppressed", {
            original_is_blow = original.is_blow,
            original_is_large_down = original.is_large_down,
            original_is_lean_back = original.is_lean_back,
            original_is_stun = original.is_stun,
            reaction_component = self:address(component) or "unavailable",
        })
    -- 플래그 억제만으로는 OnEachDamage 의 확률 플린치·스텝 푸시를 막지
    -- 못한다 (2026-08-18 16회 피격 전부 플래그 false 인데 조작 불능 재현).
    -- 훅 밖 0ms 청소가 침입 반응 액션을 읽고 필요 시 끊는다.
    self:schedule_mounted_hit_reaction_cancel()
    return nil
end

return Reactions
