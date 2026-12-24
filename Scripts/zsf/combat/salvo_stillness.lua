-- 살보 보호 창의 정지 lease. 스톡 오토모 추적·이동 AI 가 발사 창 동안
-- 조이를 끌고 다니면 발사 몽타주 위로 달리기가 겹쳐 런처가 덜렁거린다
-- (2026-08-20 실게임). 헬기 탑승 lease 와 같은 규칙으로 조이 controller 의
-- ActionsComp Tick 만 창 동안 멈추고 잔여 속도를 한 번 지운다. 켜져 있던
-- Tick 만 소유하며(이미 꺼진 것은 헬기 lease 등 외부 소유로 존중), 해제는
-- 소유한 경우에만 되돌린다. 미사일 모듈의 무변이 릴리스 게이트를 지키기
-- 위해 이 개입은 살보 파일 밖의 이 모듈이 소유한다. 실행 중 액션을
-- 종료시키지 않고 평가만 일시 정지한다는 점에서 금지된 액션 강제 종료
-- 경로와 다르며, run14 에서 살보 창의 AI 정지와 발사 무간섭이 실증됐다.
local SalvoStillness = {}
local UnrealParam = require("zsf.unreal_param")

local unwrap = UnrealParam.unwrap

-- 반환: (lease 테이블 또는 nil, 사유 문자열). movement_object 가 오면
-- 잔여 속도를 함께 지운다. 사유는 acquired / already_disabled(외부 소유
-- 존중) / controller_unavailable / actions_comp_unavailable /
-- disable_failed - "획득 실패"가 외부 소유인지 진짜 실패인지 로그에서
-- 분별하기 위한 값이다.
function SalvoStillness.acquire(ue, zoe, movement_object)
    local lease = nil
    local reason = "controller_unavailable"
    if zoe == nil or not ue:is_valid(zoe).ok then return nil, reason end
    local dispatched, acquired = pcall(function()
        local controller = unwrap(zoe:GetController())
        if controller == nil or not ue:is_valid(controller).ok then
            return
        end
        reason = "actions_comp_unavailable"
        local read = ue:member(controller, "ActionsComp", function(value)
            return value ~= nil, "expected a non-nil value"
        end)
        local actions_comp = read.ok and unwrap(read.value) or nil
        if actions_comp == nil or not ue:is_valid(actions_comp).ok then
            return
        end
        local enabled = unwrap(actions_comp:IsComponentTickEnabled())
        if enabled ~= true then
            reason = enabled == false and "already_disabled"
                or "tick_state_unavailable"
            return
        end
        -- Record responsibility before a setter that can partially succeed
        -- and then throw. Never strand disabled AI after failed verification.
        lease = { actions_comp = actions_comp }
        if not ue:is_valid(actions_comp).ok then return end
        actions_comp:SetComponentTickEnabled(false)
        if ue:is_valid(actions_comp).ok
            and unwrap(actions_comp:IsComponentTickEnabled()) == false
        then
            reason = "acquired"
            return true
        end
    end)
    if lease ~= nil and (not dispatched or acquired ~= true) then
        reason = "disable_failed"
        if SalvoStillness.release(ue, lease) then
            lease = nil
        else
            -- The owning salvo will retry release at its normal terminal.
            reason = "disable_failed_cleanup_retained"
        end
    end
    if movement_object ~= nil and ue:is_valid(movement_object).ok then
        pcall(function()
            movement_object:StopMovementImmediately()
        end)
    end
    return lease, reason
end

-- 소유한 lease 만 복구한다. 다른 보호 해제보다 먼저 호출해 스톡 AI 가
-- 창 종료와 함께 즉시 소유권을 되찾게 한다.
function SalvoStillness.release(ue, lease)
    if lease == nil or lease.actions_comp == nil then
        return false
    end
    local restored = false
    pcall(function()
        if ue:is_valid(lease.actions_comp).ok then
            lease.actions_comp:SetComponentTickEnabled(true)
            restored = ue:is_valid(lease.actions_comp).ok
                and unwrap(lease.actions_comp:IsComponentTickEnabled()) == true
        end
    end)
    return restored
end

-- 복구 + 검증·수리. 2026-08-20 실측: 해제 이벤트가 찍히고도 +3초 probe
-- 에서 현재 ActionsComp Tick 이 false 로 남아 조이가 동결된 대시/스턴
-- 액션 위에서 떨며 정지했다 - 창 중 컴포넌트 교체나 lease 대상 무효화로
-- lease 복구가 현재 컴포넌트에 닿지 않는 사례다. lease 를 소유했던
-- 창에 한해(=우리가 껐던 창), 현재 컴포넌트의 꺼진 Tick 을 직접
-- 되살린다. 헬기 세션이 정지를 소유 중이면 손대지 않는다.
-- 반환: restored(lease 복구), repaired(현재 컴포넌트 수리).
function SalvoStillness.release_and_repair(ue, lease, zoe_actor, external_owner)
    local restored = SalvoStillness.release(ue, lease)
    local repaired = false
    if lease == nil or external_owner == true then
        return restored, repaired
    end
    pcall(function()
        if zoe_actor == nil or not ue:is_valid(zoe_actor).ok then
            return
        end
        local controller = unwrap(zoe_actor:GetController())
        if controller == nil or not ue:is_valid(controller).ok then
            return
        end
        local read = ue:member(controller, "ActionsComp", function(value)
            return value ~= nil, "expected a non-nil value"
        end)
        local current = read.ok and unwrap(read.value) or nil
        if current == nil or not ue:is_valid(current).ok then
            return
        end
        if unwrap(current:IsComponentTickEnabled()) == false then
            current:SetComponentTickEnabled(true)
            repaired = ue:is_valid(current).ok
                and unwrap(current:IsComponentTickEnabled()) == true
        end
    end)
    return restored, repaired
end

-- AllCancel 승계 의무(0.8.32): 네이티브는 경성 리액션(BP_AIAction_
-- Damage/Stun/BlowAway 등) 동안 ActionsComp 틱을 끄고 리액션 종료가
-- 다시 켠다. AllCancel 이 그 리액션을 죽이면 다시 켤 주인이 사라져
-- 조준·회전이 동결된다(2026-08-20 "동결 정지"의 재발 경로 - 0.8.31
-- 살보 캐던스 복구로 충돌 확률 급증, 08:37:27/46 already_disabled +
-- 08:37:52 Combat 액션 위 tick=false 실측). 소유자를 죽인 쪽이 복구
-- 의무를 승계한다. 틱 변이는 무변이 게이트에 따라 이 모듈이 소유한다.
-- 반환: nil(이미 켜짐/판독 불가 - 개입 없음) 또는 boolean(복구 결과).
function SalvoStillness.reenable_if_disabled(ue, component)
    local reenabled = nil
    pcall(function()
        if component == nil or not ue:is_valid(component).ok then
            return
        end
        if unwrap(component:IsComponentTickEnabled()) == false then
            component:SetComponentTickEnabled(true)
            reenabled = ue:is_valid(component).ok
                and unwrap(component:IsComponentTickEnabled()) == true
        end
    end)
    return reenabled
end

return SalvoStillness
