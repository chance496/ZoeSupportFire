-- 살보 동안 조이의 AI 를 세워 둔다. 소총을 치우기 전부터 소총이 돌아올 때까지다. 깨어 있으면
-- 발 사이에 몸을 돌리거나 걸어가고, 표적이 죽거나 플레이어가 멀어지는 순간 전투를 끝낸다.
-- 그러면 게임이 손에서 런처를 거둔다.
--
-- AI 컴포넌트의 Tick 을 끄는 것만으로는 모자란다. 엔진은 지금 액션이 Tick 에서 할 일이 없으면
-- (정해 둔 곳으로 가는 대시 따위) 스스로 끄고, 다음 이벤트(대시가 끝남, 명령, 피격)에서 다시
-- 켠다. 그래서 꺼져 있다고 임자가 있는 것이 아니고, 꺼 두어도 꺼진 채로 있지 않는다.
-- bCanEverTick 이 false 면 엔진의 스위치가 듣지 않는다. 그 사이의 이벤트는 컴포넌트의 줄에서
-- 기다렸다가 풀린 뒤에 처리된다.
--
-- 잠금은 컴포넌트 자신에 남으므로 따로 적어 둘 것이 없다. 살보 없이 잠긴 것은 풀면 된다.
local UnrealParam = require("zsf.unreal_param")

local unwrap = UnrealParam.unwrap

local SalvoStillness = {}

local function ai_component(ue, zoe)
    if zoe == nil or not ue:is_valid(zoe).ok then return nil end
    local controller = ue:method_object(zoe, "GetController")
    if not controller.ok then return nil end
    local read = ue:member(controller.value, "ActionsComp", function(value)
        return value ~= nil, "expected a non-nil value"
    end)
    local component = read.ok and unwrap(read.value) or nil
    if component == nil or not ue:is_valid(component).ok then return nil end
    return component
end

local function set(component, running)
    -- 잠긴 동안에는 SetComponentTickEnabled 가 듣지 않는다: 끈 뒤에 잠그고, 푼 뒤에 켠다.
    if running then
        pcall(function() component.PrimaryComponentTick.bCanEverTick = true end)
    end
    pcall(function() component:SetComponentTickEnabled(running) end)
    if not running then
        pcall(function() component.PrimaryComponentTick.bCanEverTick = false end)
    end
end

local function read(component)
    local running, unlocked = nil, nil
    pcall(function() running = unwrap(component:IsComponentTickEnabled()) end)
    pcall(function()
        unlocked = unwrap(component.PrimaryComponentTick.bCanEverTick)
    end)
    return running, unlocked
end

-- 얼마나 되었는지를 돌려준다: held, tick_only(이벤트에 깰 수 있다), awake, unavailable.
function SalvoStillness.hold(ue, zoe)
    local component = ai_component(ue, zoe)
    if component == nil then return "unavailable" end
    set(component, false)
    local running, unlocked = read(component)
    if running ~= false then return "awake" end
    return unlocked == false and "held" or "tick_only"
end

-- 다시 켜는 것은 언제나 해가 없다. 할 일이 없으면 엔진이 바로 끈다.
function SalvoStillness.let_go(ue, zoe)
    local component = ai_component(ue, zoe)
    if component == nil then return false end
    set(component, true)
    return read(component) == true
end

return SalvoStillness
