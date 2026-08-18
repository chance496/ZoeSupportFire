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

-- 4. 훅 식별. 핸들 자체의 GetAddress 는 이 빌드에서 쓰레기 값(-4097)이라
--    쓸 수 없다 (2026-08-17 19:42 로그로 확정). 훅은 핸들의 소유
--    NPC(ShooterHuman) 주소를 조이 관찰자의 actor_address 와 비교한다.
--    조이 소유 핸들이면서 런처 단계일 때만 false 로 덮는다.
local ZOE_ACTOR_ADDRESS = 2882267934864
local OTHER_ACTOR_ADDRESS = 2881029484960
local PARAMETER_STORAGE_ADDRESS = -4097

local function new_actor(address)
    local actor = {}
    function actor:IsValid()
        return true
    end
    function actor:GetAddress()
        return address
    end
    return actor
end

-- 핸들의 GetAddress 는 실제 빌드처럼 쓰레기 값을 돌려주게 한다. 소유
-- NPC 식별이 그 값에 절대 의존하지 않음을 함께 고정한다.
local function new_handle(owner)
    local handle = { ShooterHuman = owner }
    function handle:IsValid()
        return true
    end
    function handle:GetAddress()
        return PARAMETER_STORAGE_ADDRESS
    end
    return handle
end

local function new_parameter(handle)
    local parameter = {}
    function parameter:IsValid()
        return true
    end
    function parameter:get()
        return handle
    end
    function parameter:GetAddress()
        return PARAMETER_STORAGE_ADDRESS
    end
    return parameter
end

do
    local logger = new_logger()
    local hooks = new_hooks()
    local director, root = new_director(logger, hooks)
    root.zoe = { actor_address = tostring(ZOE_ACTOR_ADDRESS) }
    local zoe_handle = new_handle(new_actor(ZOE_ACTOR_ADDRESS))
    local patched = director:suppress_melee_with_gun({})

    assert_true(patched.ok, "the suppression hooks install")
    assert_equal(#hooks.registrations, 3,
        "the query hook and both swing-begin hooks (with-gun and bare"
            .. " melee) are registered")
    assert_true(logger:find("melee_with_gun_patch") ~= nil,
        "the per-generation install is logged")

    local registration = nil
    local swing = nil
    for _, entry in ipairs(hooks.registrations) do
        if entry.key == "zsf_zoe_melee_with_gun" then
            registration = entry
        elseif entry.key == "zsf_zoe_melee_swing_begin" then
            swing = entry
        end
    end
    assert_true(registration ~= nil, "the query hook is registered")
    assert_equal(registration.path,
        "/Script/Pal.PalNPCAIWeaponHandle:GetIsMeleeAttackWithGun",
        "the query boundary is hooked")
    assert_equal(registration.before, nil,
        "the return value only exists after the call, so no pre-callback")
    assert_equal(type(registration.after), "function",
        "the override runs as the post-callback")
    assert_true(swing ~= nil, "the swing-begin hook is registered")
    assert_equal(swing.path,
        "/Game/Pal/Blueprint/Action/NPC/BP_Action_NPC_MeleeAttackWithGun."
            .. "BP_Action_NPC_MeleeAttackWithGun_C:OnBeginAction",
        "the swing action's BP begin event is hooked")
    assert_equal(type(swing.after), "function",
        "the swing preempt runs as the post-callback")

    -- 재호출은 훅을 다시 걸지 않는다.
    assert_true(director:suppress_melee_with_gun({}).ok,
        "a repeated install call is idempotent")
    assert_equal(#hooks.registrations, 3,
        "the hooks are registered exactly once")

    -- 훅 콜백. 조이 소유 핸들이면서 런처 단계일 때만 false 로 덮는다.
    local state = root.weapon_director
    local overrides = 0
    local return_value = {}
    function return_value:set(value)
        assert_equal(value, false, "the override always writes false")
        overrides = overrides + 1
    end

    local callback = registration.after
    state.launcher_equipped = false
    callback(new_parameter(zoe_handle), return_value)
    assert_equal(overrides, 0,
        "a rifle-carrying Zoe keeps the stock melee decision")

    -- 창이 닫힌 뒤의 질의는 소유 NPC 조차 읽지 않고 빠진다. 이 훅은 모든
    -- 총기 NPC 의 근접 질의마다 발화하므로 닫힌 창의 비용이 상시 비용이다.
    local unreadable_queries = 0
    local counting_parameter = {}
    function counting_parameter:get()
        unreadable_queries = unreadable_queries + 1
        return zoe_handle
    end
    callback(counting_parameter, return_value)
    assert_equal(unreadable_queries, 0,
        "a closed window costs no handle reflection")

    state.launcher_equipped = true
    callback(
        new_parameter(new_handle(new_actor(OTHER_ACTOR_ADDRESS))),
        return_value
    )
    assert_equal(overrides, 0, "another NPC's handle is never overridden")

    -- 소유 NPC 주소가 파라미터 저장소 쓰레기 값이면 일치로 치지 않는다.
    callback(
        new_parameter(new_handle(new_actor(PARAMETER_STORAGE_ADDRESS))),
        return_value
    )
    assert_equal(overrides, 0,
        "a garbage owner address never matches any NPC")

    -- 소유 NPC 가 없는 핸들도 조용히 지나간다.
    callback(new_parameter(new_handle(nil)), return_value)
    assert_equal(overrides, 0, "an ownerless handle is never overridden")

    callback(new_parameter(zoe_handle), return_value)
    assert_equal(overrides, 1,
        "the Zoe-owned handle is suppressed inside the window")
    assert_equal(state.melee_override_applied, 1, "the override is counted")
    assert_equal(state.melee_query_observations, 6, "every query is counted")

    -- 세대마다 한 줄. 첫 발화 그대로를 남겨 다음 로그에서 "훅이 살아 있는가
    -- / 조이만 골라내는가 / 창 안이었는가"를 바로 읽을 수 있다.
    local observed = logger:find("melee_with_gun_query_observed")
    assert_true(observed ~= nil, "the first query per generation is logged once")
    assert_equal(observed.fields.zoe_handle, true,
        "the one-shot log proves the hook resolves the Zoe-owned handle")
    assert_equal(observed.fields.launcher_phase, false,
        "the one-shot log keeps the first observation, not a later match")
    assert_equal(observed.fields.overridden, false,
        "the first out-of-phase query overrode nothing")

    -- 휘두르기 시작 훅. 조이 소유 + 런처 단계에서만 0ms 취소를 예약하고,
    -- 취소는 훅 밖(예약 콜백)에서 캐릭터 ActionComponent 를 통해 돈다.
    local scheduled = {}
    root.actions = {}
    function root.actions:schedule_unique(key, delay_ms, token, callback)
        scheduled[#scheduled + 1] = {
            key = key,
            delay_ms = delay_ms,
            token = token,
            callback = callback,
        }
        return true
    end
    function root:make_actor_token(action_id)
        return { action_id = action_id, scope = "actor" }
    end
    function root:next_action_id()
        return 777
    end
    local cancels = 0
    root.weapon_director_actor = {
        GetActionComponent = function(_self)
            return {
                CancelAllAction = function(_component)
                    cancels = cancels + 1
                end,
            }
        end,
    }

    local function new_action(owner)
        local action = {}
        function action:IsValid()
            return true
        end
        function action:GetActionCharacter()
            return owner
        end
        return action
    end
    local function new_action_parameter(action)
        local parameter = {}
        function parameter:get()
            return action
        end
        return parameter
    end

    local swing_callback = swing.after
    state.launcher_equipped = false
    swing_callback(new_action_parameter(new_action(new_actor(ZOE_ACTOR_ADDRESS))))
    assert_equal(#scheduled, 0,
        "a rifle-phase swing keeps the stock melee behavior")

    state.launcher_equipped = true
    swing_callback(new_action_parameter(new_action(new_actor(OTHER_ACTOR_ADDRESS))))
    assert_equal(#scheduled, 0, "another NPC's swing is never preempted")

    swing_callback(new_action_parameter(new_action(new_actor(ZOE_ACTOR_ADDRESS))))
    assert_equal(#scheduled, 1,
        "the Zoe swing inside the window schedules exactly one preempt")
    assert_equal(scheduled[1].key, "weapon_director:melee_swing_preempt",
        "the preempt uses its unique coalescing key")
    assert_equal(scheduled[1].delay_ms, 0, "the preempt runs on the next tick")
    assert_equal(scheduled[1].token.scope, "actor",
        "the preempt survives combat-target changes")

    assert_true(scheduled[1].callback().ok ~= nil, "the preempt callback runs")
    assert_equal(cancels, 1, "the swing action is cancelled outside the hook")
    assert_equal(state.melee_swing_preempts, 1, "the preempt is counted")
    assert_true(logger:find("melee_swing_preempted") ~= nil,
        "the first preempt per generation is logged")

    -- 예약과 실행 사이에 창이 닫히면 취소하지 않는다.
    swing_callback(new_action_parameter(new_action(new_actor(ZOE_ACTOR_ADDRESS))))
    assert_equal(#scheduled, 2, "a later swing schedules another preempt")
    state.launcher_equipped = false
    scheduled[2].callback()
    assert_equal(cancels, 1,
        "a preempt landing after the window closed cancels nothing")
end

-- 5. 원거리 어그로 절단(근본판 ②)은 스톡 종료 API 로 교전을 닫는다:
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

io.write(
    "P2_HELICOPTER_QUIESCE_MELEE_SCOPE_TEST PASS ",
    "quiesce_arms_assault_restore=true launcher_phase_window=true ",
    "melee_scope=zoe_shooter_human_only garbage_owner_address_rejected=true ",
    "ranged_aggro_cut=stock_battle_apis_once_per_generation\n"
)
