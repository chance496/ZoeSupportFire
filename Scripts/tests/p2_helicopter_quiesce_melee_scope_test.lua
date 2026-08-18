package.path = "./?.lua;./?/init.lua;" .. package.path

local Result = require("zsf.result")
local UE = require("zsf.ue")
local WeaponDirector = require("zsf.combat.weapon_director")

local S = WeaponDirector.STATES

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function new_logger()
    local logger = { records = {} }
    function logger:emit(level, event, fields)
        self.records[#self.records + 1] = {
            level = level,
            event = event,
            fields = fields or {},
        }
    end
    function logger:result(level, event, _result, fields)
        self:emit(level, event, fields)
    end
    function logger:find(event)
        for _, record in ipairs(self.records) do
            if record.event == event then
                return record
            end
        end
        return nil
    end
    return logger
end

local function new_hooks()
    local hooks = { registrations = {} }
    function hooks:register_hook(key, path, before, after)
        self.registrations[#self.registrations + 1] = {
            key = key,
            path = path,
            before = before,
            after = after,
        }
        return Result.ok(true, "registered", "test_register_hook")
    end
    return hooks
end

local function new_director(logger, hooks)
    local root = {
        actor_generation = 3,
        hooks = hooks,
        weapon_action = nil,
    }
    local director = WeaponDirector.new(root, UE.new({}), logger, nil, nil)
    return director, root
end

-- 1. 헬기 세션 정리는 살보 기록만 버려서는 안 된다. MISSILE_LAUNCHER_READY
--    가 종단 근거 없이 남으면 observe 가 그 상태를 영원히 "살보 진행 중"
--    으로 읽어 소총 복원이 시작되지 않고, 탑승 게이트가 런처를 무한정
--    기다리다 접근 타임아웃으로 끝난다 (2026-08-17 실게임 로그).
do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local state = root.weapon_director
    state.state = S.MISSILE_LAUNCHER_READY
    state.launcher_equipped = false
    director.native_salvo = {
        completed = false,
        failed = false,
        trigger_held = false,
    }

    assert_true(director:quiesce_for_helicopter("helicopter_session_started").ok,
        "quiesce reports success")
    assert_equal(director.native_salvo, nil, "the live salvo record is retired")
    assert_equal(state.state, S.EVALUATING,
        "the launcher-ready wait is closed instead of left unfalsifiable")
    assert_equal(state.launcher_equipped, true,
        "the equipped launcher stays visible to the approach handoff gate")

    local quiesced = logger:find("weapon_quiesced_for_helicopter")
    assert_true(quiesced ~= nil, "quiesce is logged")
    assert_equal(quiesced.fields.assault_restore_armed, true,
        "the log states that assault restoration is armed")
    assert_equal(quiesced.fields.salvo_retired, true, "the salvo is retired")
end

-- 2. 살보 없이 런처만 준비된 상태에서 세션이 시작돼도 같은 자리에서 막힌다.
do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local state = root.weapon_director
    state.state = S.MISSILE_LAUNCHER_READY

    assert_true(director:quiesce_for_helicopter("helicopter_session_started").ok,
        "quiesce succeeds without a salvo record")
    assert_equal(state.state, S.EVALUATING, "the launcher-ready wait is closed")
    assert_equal(state.launcher_equipped, true, "the launcher stays declared")
end

-- 2b. 미사일 준비 실패(BLOCKED 백오프) 중 런처가 장착된 채 세션이 시작되면
--     상태를 내려 복원이 시작될 수 있어야 한다. BLOCKED 로 남으면
--     BLOCKED→ACTION_ACTIVE 가 불법 전이라 소총 복원이 매번 조용히
--     실패하고 탑승 게이트가 런처를 무한 대기한다 (2026-08-17 21:26).
do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local state = root.weapon_director
    state.state = S.BLOCKED
    state.launcher_equipped = true

    assert_true(director:quiesce_for_helicopter("helicopter_session_started").ok,
        "quiesce succeeds from a blocked missile backoff")
    assert_equal(state.state, S.EVALUATING,
        "the blocked latch state is lowered so assault restore can begin")

    local quiesced = logger:find("weapon_quiesced_for_helicopter")
    assert_true(quiesced ~= nil, "quiesce is logged")
    assert_equal(quiesced.fields.assault_restore_armed, true,
        "the log states that assault restoration is armed")
end

-- 2c. 세션이 무기 사이클 도중(런처 장착 진행·소총 반환) 시작되면 장착
--     사실을 선제 기록하고 인계를 열어야 한다. 방금 디스패치된 장착은
--     quiesce 직후 착탄하는데, 그것을 관찰할 관찰자는 launcher_equipped
--     가 참이어야 돌고 인계는 그 관찰자가 있어야 열린다 — 순환 대기로
--     탑승 게이트가 굶어 approach_timeout 이 났다 (2026-08-18: quiesce
--     3회 연속 assault_restore_armed=false 뒤 clearance 반복·헬기 소멸).
do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local state = root.weapon_director
    state.state = S.WAITING_FOR_MISSILE_LAUNCHER_READY
    state.requested_weapon = "MISSILE_LAUNCHER"
    state.launcher_equipped = false

    assert_true(director:quiesce_for_helicopter("helicopter_session_started").ok,
        "quiesce succeeds mid launcher cycle")
    assert_equal(state.state, S.EVALUATING,
        "the interrupted launcher cycle lowers to the restore-capable state")
    assert_equal(state.launcher_equipped, true,
        "the in-flight launcher equip is declared to the approach handoff")
    local quiesced = logger:find("weapon_quiesced_for_helicopter")
    assert_true(quiesced ~= nil, "quiesce is logged")
    assert_equal(quiesced.fields.assault_restore_armed, true,
        "the mid-cycle quiesce arms assault restoration")

    -- 소총 반환 트랜잭션 도중의 세션 시작도 같은 계약이다.
    local logger2 = new_logger()
    local director2, root2 = new_director(logger2, new_hooks())
    local state2 = root2.weapon_director
    state2.state = S.ACTION_ACTIVE
    state2.requested_weapon = "ASSAULT_RIFLE"
    state2.launcher_equipped = false

    assert_true(
        director2:quiesce_for_helicopter("helicopter_session_started").ok,
        "quiesce succeeds mid assault restore"
    )
    assert_equal(state2.state, S.EVALUATING,
        "the interrupted restore lowers to the restore-capable state")
    assert_equal(state2.launcher_equipped, true,
        "the possibly-still-equipped launcher stays declared")
end

-- 3. 억제 창. 런처 단계 밖(소총 대기)에서는 창이 닫혀 있어야 원래 근접 AI
--    가 살아나고 접근-금지-후퇴 진동이 생기지 않는다.
do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local state = root.weapon_director

    assert_equal(director:launcher_phase_active(), false,
        "an idle rifle-carrying Zoe is outside the suppression window")

    state.launcher_equipped = true
    assert_true(director:launcher_phase_active(), "an equipped launcher opens it")
    state.launcher_equipped = false

    state.state = S.MISSILE_LAUNCHER_READY
    assert_true(director:launcher_phase_active(), "a ready launcher opens it")
    state.state = S.EVALUATING

    state.action_id = 7
    assert_true(director:launcher_phase_active(),
        "an owned weapon transaction keeps the window open through restore")
    state.action_id = nil

    director.native_salvo = { completed = false, failed = false }
    assert_true(director:launcher_phase_active(), "a live salvo opens it")
end

-- 4. 원거리 어그로 절단(근본판 ②)은 스톡 종료 API 로 교전을 닫는다:
--    배틀 매니저에서 그 적을 제거(Escape)하고 조이 hate 를 음수로 상쇄한다.
--    표적당 세대별 1회만 시도하며, 하차 진입점은 교전 반경 안 표적을
--    건드리지 않는다.
do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local zoe = { address = "zoe_actor" }
    root.weapon_director_actor = zoe
    local enemy = { address = "far_enemy" }
    local utility = { address = "pal_utility" }
    local manager = { address = "battle_manager" }
    local controller = { address = "zoe_controller" }
    local hate = { address = "hate_system" }
    local removed = {}
    local hate_changes = {}
    director.ue = {
        static_find = function(_, path)
            assert_equal(path, "/Script/Pal.Default__PalUtility",
                "the stock utility CDO is resolved")
            return Result.ok(utility, "found", "test")
        end,
        method_object = function(_, target, name, ...)
            if target == utility and name == "GetBattleManager" then
                local args = table.pack(...)
                assert_equal(args[1], zoe,
                    "the world context is the deployed Zoe actor")
                return Result.ok(manager, name, "test")
            end
            if target == zoe and name == "GetController" then
                return Result.ok(controller, name, "test")
            end
            if target == controller and name == "GetHateSystem" then
                return Result.ok(hate, name, "test")
            end
            return Result.err("missing", name, "test")
        end,
        method = function(_, target, name, _validator, ...)
            if target == manager
                and name == "RemoveEnemyActor_AllPlayer"
            then
                local args = table.pack(...)
                removed[#removed + 1] = {
                    enemy = args[1],
                    finish = args[2],
                }
                return Result.ok(true, name, "test")
            end
            if target == hate and name == "ChangeHate" then
                local args = table.pack(...)
                hate_changes[#hate_changes + 1] = {
                    enemy = args[1],
                    value = args[2],
                }
                return Result.ok(true, name, "test")
            end
            return Result.err("missing", name, "test")
        end,
    }
    local target = {
        target = enemy,
        target_address = "far_enemy",
        distance_m = 750,
    }
    assert_true(director:cut_far_target_aggro(target, "distance_gate"),
        "a far target is cut through the stock battle APIs")
    assert_equal(#removed, 1, "the enemy leaves the player battle list once")
    assert_equal(removed[1].enemy, enemy,
        "the exact far enemy actor is removed")
    assert_equal(removed[1].finish, 1,
        "the escape finish type closes the conflict")
    assert_equal(#hate_changes, 1, "Zoe hate is cut once")
    assert_equal(hate_changes[1].enemy, enemy,
        "the exact far enemy actor loses hate")
    assert_true(hate_changes[1].value < 0,
        "hate is cut with a negative delta")
    assert_true(logger:find("ranged_aggro_cut") ~= nil,
        "the aggro cut is observable")

    assert_equal(director:cut_far_target_aggro(target, "distance_gate"),
        false,
        "the same target is cut once per generation")
    assert_equal(#removed, 1, "the dedup prevents repeated battle removals")

    root.actor_generation = root.actor_generation + 1
    assert_true(director:cut_far_target_aggro(target, "distance_gate"),
        "a new Zoe generation may cut the same address again")
    assert_equal(#removed, 2, "the new generation performs a fresh cut")

    director.target_context = function()
        return Result.ok({
            target_present = true,
            target = enemy,
            target_address = "near_enemy",
            distance_m = 50,
        }, "ok", "test")
    end
    assert_equal(
        director:cut_far_target_aggro_after_dismount("dismount"),
        false,
        "a near target is never cut at dismount"
    )
    assert_equal(#removed, 2,
        "dismount leaves in-range engagements untouched")
end

-- 5. 살보 창의 AI 전투 정지. 근접(주먹질)은 컨트롤러 PalAIActionComponent
--    트리의 자식 액션이라(2026-08-19 run13 카운터 실측) 캐릭터 컴포넌트
--    게이트로는 잡히지 않는다. 예약 직후 현재 자식을 종료(이동 요청
--    청소)한 뒤 컴포넌트 틱을 정지하고, 복원·유예·워치독이 정확히 한
--    번만 되살린다.
local function new_ai_tree_actor()
    local record = {
        terminated_classes = {},
        tick_writes = {},
    }
    local function uobject(name, address)
        local object = { name = name, address = address }
        function object:IsValid()
            return true
        end
        function object:GetAddress()
            return address
        end
        function object:GetFullName()
            return name
        end
        return object
    end
    local child_class = uobject("Class /Test.MeleeChild_C", 5100)
    local top = uobject("PalAIActionCombat_Standard /Test.Top", 5001)
    local child = uobject("BP_Action_NPC_MeleeAttack_C /Test.Child", 5002)
    function top:GetClass()
        return uobject("Class /Test.Combat_C", 5090)
    end
    function child:GetClass()
        return child_class
    end
    local component = uobject("ActionsComp /Test.Comp", 5200)
    function component:GetCurrentTopParentAction_BP()
        return top
    end
    function component:GetCurrentAction_BP()
        return child
    end
    function component:TerminateCurrentActionByClass(cls)
        record.terminated_classes[#record.terminated_classes + 1] = cls
        return true
    end
    function component:SetComponentTickEnabled(enabled)
        record.tick_writes[#record.tick_writes + 1] = enabled
        return true
    end
    local controller = uobject("Controller /Test.Controller", 5300)
    function controller:GetAIActionComponent()
        return component
    end
    local actor = uobject("Zoe /Test.Zoe", 5400)
    function actor:GetController()
        return controller
    end
    record.component = component
    record.child_class = child_class
    record.actor = actor
    return record
end

do
    local logger = new_logger()
    local director, root = new_director(logger, new_hooks())
    local state = root.weapon_director
    local tree = new_ai_tree_actor()
    local context = { zoe_actor = tree.actor }

    director:suspend_native_combat_for_salvo(context)
    assert_equal(state.native_combat_suspended, true,
        "the salvo window owns native combat")
    assert_equal(#tree.terminated_classes, 1,
        "the running melee child action is terminated before the freeze")
    assert_equal(tree.terminated_classes[1], tree.child_class,
        "termination targets the current child's class")
    assert_equal(#tree.tick_writes, 1, "the component tick is written once")
    assert_equal(tree.tick_writes[1], false, "the tick is disabled")
    assert_true(logger:find("native_combat_suspended_for_salvo") ~= nil,
        "the suspension is logged")

    director:suspend_native_combat_for_salvo(context)
    assert_equal(#tree.tick_writes, 1,
        "a second suspend inside the window is a no-op")

    director:resume_native_combat_after_salvo("assault_combat_restart")
    assert_equal(state.native_combat_suspended, false,
        "the restore hands combat back to the native AI")
    assert_equal(#tree.tick_writes, 2, "the resume writes the tick once")
    assert_equal(tree.tick_writes[2], true, "the tick is re-enabled")
    assert_true(logger:find("native_combat_resumed_after_salvo") ~= nil,
        "the resume is logged")

    director:resume_native_combat_after_salvo("phase_closed_watchdog")
    assert_equal(#tree.tick_writes, 2,
        "a resume without a live suspension is a no-op")
end

io.write(
    "P2_HELICOPTER_QUIESCE_MELEE_SCOPE_TEST PASS ",
    "quiesce_arms_assault_restore=true launcher_phase_window=true ",
    "melee_suppression=salvo_native_combat_suspension ",
    "ranged_aggro_cut=stock_battle_apis_once_per_generation\n"
)
