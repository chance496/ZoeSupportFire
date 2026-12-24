-- 조이가 스스로 하는 사격은 게임의 액션 BP_NPCAction_WeaponUse 다. 자리로 걷기(0.01초마다), 겨눈 지
-- 0.5초 뒤의 방아쇠, 3초 뒤의 끝내기를 타이머로 잇는데, 마지막에 건 타이머 하나만 기억한다. 그
-- 사이에 손이 비거나 표적이 죽으면 끝내기를 새로 걸면서 돌고 있던 것을 잊는다. 잊힌 타이머는
-- 멈추지 않고, 그때 손에 든 것으로 방아쇠를 당긴다: 빈손이면 주먹질, 런처면 다섯째 미사일이다.
-- 잊힌 걷기는 겨누기를 끝없이 되풀이한다. 겨누는 순간에 전투가 끝나기만 해도 일어난다
-- (2026-12-24 실측: 표적이 살아 있고 플레이어가 멀어질 때).
--
-- 그래서 끝내기를 건 바로 뒤에, 그 앞에 걸린 것을 지운다. UE4SS 는 블루프린트 함수의 훅을 함수가
-- 끝난 뒤에 부르므로 남는 것은 방금 건 끝내기뿐이다. 다른 NPC 의 사격은 건드리지 않는다.
--
-- 끝내기를 거는 길은 둘이다. 총을 들었으면 재장전부터 하고(OnReloadMotionEnd), 빈손이면 바로
-- 끝낸다(SetEndAction). 재장전하다 손이 비면 재장전의 끝이 잊혀, 다음 사격의 방아쇠를 중간에 놓는다.
-- 바로 끝내기로 했으면 그것도 지운다.
--
-- 방아쇠(StartShoot)는 손을 보지 않고 당긴다. 액션은 매 프레임 손이 비었는지 보지만, 보고 난 뒤 같은
-- 프레임에 손이 비면 방아쇠가 먼저다. 그렇게 비우면 12번 중 12번 주먹질이고, 당긴 그 자리에서 놓으면
-- 8번 중 0번이다(2026-12-24 실측). 그래서 빈손으로 당긴 방아쇠는 바로 놓는다.
--
-- 쏘는 도중에 손이 비면 게임이 그 방아쇠를 빈손으로 한 번 더 당긴다. 끝내기는 무기 쪽만 놓고 쏘는
-- 상태를 남기기도 하므로 빈손으로 끝낼 때도 확실히 놓는다. 전투가 끝나자마자 다음 전투가 시작되면
-- 게임은 소총을 치웠다가 0.1초 뒤에 새로 쥐여 준다. 액션이 그 사이를 못 보고 지나가면(멀리 있을 때는
-- 드물게 돈다) 새 소총을 든 채 주먹질을 이어 간다. 소총이 손에 들어오는 순간 앞의 방아쇠를 놓으면
-- 게임이 새 소총으로 다시 당긴다(2026-12-24 실측).
local Result = require("zsf.result")
local UnrealParam = require("zsf.unreal_param")

local unwrap = UnrealParam.unwrap

local ACTION = {
    package = "/Game/Pal/Blueprint/Action/NPC/BP_NPCAction_WeaponUse",
    class = "BP_NPCAction_WeaponUse_C",
    owner = "GetActionCharacter",
}
local RIFLE = {
    package = "/Game/Pal/Blueprint/Weapon/BP_AssaultRifleBase",
    class = "BP_AssaultRifleBase_C",
    owner = "GetOwnerCharacter",
}
local SYSTEM_LIBRARY = "/Script/Engine.Default__KismetSystemLibrary"
local EARLIER_STEPS = { "MoveToRange", "StartShoot", "RequestEndAction" }

local ShootingEnd = {}

local function forget_earlier_steps(ue, system, action)
    local function forget(step)
        ue:method(system, "K2_ClearTimer", nil, action, step)
    end
    for _, step in ipairs(EARLIER_STEPS) do forget(step) end
    if ue:method(system, "K2_IsTimerActive", nil, action, "SetEndAction").value == true then
        forget("OnReloadMotionEnd")
    end
end

-- 조이가 나올 때 부른다. 조이는 모드가 첫 적을 알아보기 전부터 쏜다. 첫 적을 기다리면 게임을 켠 뒤
-- 첫 전투의 몇 초가 빈다(2026-12-24 실측: 5초). 한 번 건 훅은 다음 월드에서도 이어진다: 게임은 함수를
-- 새로 올리지만 UE4SS 는 이름으로 찾는다(2026-12-24 실측).
function ShootingEnd.watch(root, ue, hooks, let_go_of_nothing, let_go)
    local system = ue:static_find(SYSTEM_LIBRARY)
    if not system.ok then return system end
    -- 걸지 못했으면 그 까닭을 준다. 이미 걸려 있으면 된 것이다.
    local function after(blueprint, event, repair)
        local path = blueprint.package .. "." .. blueprint.class .. ":" .. event
        if not ue:static_find(path).ok then
            local loaded = ue:load_blueprint_class(blueprint.package, blueprint.class)
            if not loaded.ok then return loaded end
        end
        local hooked = hooks:register_hook("zsf_shooting_" .. event, path, function(context)
            local object = unwrap(context)
            local owner = ue:method_object(object, blueprint.owner)
            local address = owner.ok and ue:address(owner.value) or owner
            if address.ok and tostring(address.value) == tostring(root.zoe.actor_address) then
                repair(owner.value, object)
            end
        end)
        if not hooked.ok and hooked.code ~= "duplicate_registration" then return hooked end
    end
    return after(ACTION, "RequestEndAction", function(zoe, action)
        forget_earlier_steps(ue, system.value, action)
        let_go_of_nothing(zoe)
    end)
        or after(ACTION, "StartShoot", let_go_of_nothing)
        or after(RIFLE, "OnAttachWeapon", let_go)
        or Result.ok(true, "zoe_shooting_watched", "watch_zoe_shooting")
end

return ShootingEnd
