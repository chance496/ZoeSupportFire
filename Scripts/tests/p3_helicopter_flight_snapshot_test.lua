package.path = "./?.lua;./?/init.lua;" .. package.path

-- 비행 스냅샷 수명주기 회귀 (2026-08-17 체공 고착 보고).
-- 조이가 하차 후에도 공중에 뜬 채 떨어지지 않고, 그 상태에서 모든 공격이
-- 마지막 조준점으로만 나가는 결함의 원인 세 가지를 고정한다.
--  1. 재탑승이 미소비 스냅샷을 덮어써 '비행 중' 상태를 원본으로 오염시킴
--  2. 캐시된 static parameter 무효 시 복원이 유예만 되고 재시도 주체가 없음
--  3. finish_session 이 미소비 스냅샷을 폐기해 MovementType=Fly 가 영구 잔존

local HelicopterService = require("zsf.helicopter.service")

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

local function new_movement(fields)
    local movement = { set_mode_calls = {} }
    for key, value in pairs(fields or {}) do
        movement[key] = value
    end
    function movement:SetMovementMode(mode, custom)
        self.set_mode_calls[#self.set_mode_calls + 1] = { mode, custom }
        self.MovementMode = mode
        self.CustomMovementMode = custom
    end
    return movement
end

local function new_service(overrides)
    local service = {
        logger = new_logger(),
        session_token = "zsf-heli:test:1",
        zoe = { name = "zoe" },
        zoe_movement_snapshot = nil,
        static_parameter = nil,
        zoe_static_parameter = HelicopterService.zoe_static_parameter,
    }
    function service:is_valid(value)
        return type(value) == "table" and value.valid ~= false
    end
    for key, value in pairs(overrides or {}) do
        service[key] = value
    end
    return service
end

-- 1. 첫 스냅샷은 원본을 캡처하고 세션 표식을 남긴다.
do
    local service = new_service()
    local movement = new_movement({
        MovementMode = 1,
        FlySpeed_Default = 420,
        FlySprintSpeed_Default = 500,
    })
    local static_parameter = { MovementType = 0 }
    HelicopterService.snapshot_zoe_flight(service, movement, static_parameter)
    local snapshot = service.zoe_movement_snapshot
    assert_true(type(snapshot) == "table", "the first snapshot is captured")
    assert_equal(snapshot.movement_type, 0, "the ground movement type is kept")
    assert_equal(snapshot.movement_mode, 1, "the walking mode is kept")
    assert_equal(snapshot.owner_session_token, "zsf-heli:test:1",
        "the snapshot records its owning session")
end

-- 2. 미소비 스냅샷은 재탑승이 덮어쓰지 못한다. 재탑승 시점의 관찰값은
--    이미 비행 상태일 수 있고, 그걸 원본으로 삼으면 복원이 비행을 복원한다.
do
    local original = {
        movement_type = 0,
        movement_mode = 1,
        owner_session_token = "zsf-heli:test:0",
    }
    local service = new_service({ zoe_movement_snapshot = original })
    local contaminated_movement = new_movement({ MovementMode = 5 })
    local contaminated_static = { MovementType = 1 }
    HelicopterService.snapshot_zoe_flight(
        service,
        contaminated_movement,
        contaminated_static
    )
    assert_equal(service.zoe_movement_snapshot, original,
        "the unconsumed original snapshot survives a re-mount")
    assert_true(
        service.logger:find("helicopter_zoe_flight_snapshot_preserved") ~= nil,
        "the preserved snapshot is logged")
end

-- 3. 복원은 무효해진 캐시 대신 조이에게서 static parameter 를 다시 찾고,
--    오염된 비행 값(MovementType=Fly, mode=Flying)은 지상값으로 소독한다.
do
    local movement = new_movement({ MovementMode = 5 })
    local fresh_static = { MovementType = 1 }
    local service = new_service({
        static_parameter = { valid = false },
        zoe_movement_snapshot = {
            movement_type = 1,
            movement_mode = 5,
            custom_movement_mode = 0,
            fly_speed_default = 420,
            owner_session_token = "zsf-heli:test:0",
        },
    })
    function service:movement_component(_actor)
        return movement
    end
    function service:get_component(_actor, _class)
        return fresh_static
    end
    local restored = HelicopterService.restore_zoe_flight(service)
    assert_true(restored, "the restore completes through the reacquired component")
    assert_equal(service.zoe_movement_snapshot, nil,
        "the snapshot is consumed on success")
    assert_equal(fresh_static.MovementType, 0,
        "the contaminated Fly movement type is grounded")
    assert_equal(movement.set_mode_calls[1][1], 1,
        "the contaminated Flying mode restores to walking")
    assert_equal(movement.FlySpeed_Default, 420,
        "ordinary snapshot fields still restore")
    local record = service.logger:find("helicopter_zoe_flight_restored")
    assert_true(record ~= nil, "the restore is logged")
    assert_equal(record.fields.movement_mode_sanitized, true,
        "the log marks that contamination was sanitized")
end

-- 4. 열거형이 문자열로 읽히는 빌드에서도 소독이 동작한다.
do
    local movement = new_movement({})
    local static_parameter = { MovementType = "EPalMonsterMovementType::Fly" }
    local service = new_service({
        static_parameter = static_parameter,
        zoe_movement_snapshot = {
            movement_type = "EPalMonsterMovementType::Fly",
            movement_mode = "Flying",
            owner_session_token = "zsf-heli:test:0",
        },
    })
    function service:movement_component(_actor)
        return movement
    end
    assert_true(HelicopterService.restore_zoe_flight(service),
        "the enum-text restore completes")
    assert_equal(static_parameter.MovementType, 0,
        "the enum-text Fly type is grounded")
    assert_equal(movement.set_mode_calls[1][1], 1,
        "the enum-text Flying mode restores to walking")
end

-- 5. 양쪽 컴포넌트가 모두 무효면 스냅샷을 소비하지 않고 유예한다.
do
    local service = new_service({
        static_parameter = { valid = false },
        zoe_movement_snapshot = {
            movement_type = 0,
            movement_mode = 1,
            owner_session_token = "zsf-heli:test:0",
        },
    })
    function service:movement_component(_actor)
        return nil
    end
    function service:get_component(_actor, _class)
        return nil
    end
    assert_equal(HelicopterService.restore_zoe_flight(service), false,
        "the restore defers")
    assert_true(type(service.zoe_movement_snapshot) == "table",
        "the deferred snapshot survives for a later retry")
    assert_true(
        service.logger:find("helicopter_zoe_flight_restore_deferred") ~= nil,
        "the deferral is logged")
end

-- 6. 세션이 끝날 때 조이가 비행 상태로 남아 있으면 지상으로 되돌리고, 아직 못 되돌린
--    지상 원본은 다음 탑승이 쓰도록 남긴다.
do
    local helicopter_source = require("tests.helicopter_source")
    local movement = new_movement({ MovementMode = 5 })
    movement.SetMovementMode = function(self, mode) self.MovementMode = mode end
    local static_parameter = { MovementType = 1 }
    local service = new_service({
        movement_mode = HelicopterService.movement_mode,
        restore_zoe_flight = HelicopterService.restore_zoe_flight,
        static_parameter = static_parameter,
    })
    function service:movement_component() return movement end
    HelicopterService.ground_zoe(service, "session_finish")
    assert_equal(movement.MovementMode, 1, "a flying Zoe walks again")
    assert_equal(static_parameter.MovementType, 0, "her partner AI does not lift her again")

    local kept = {}
    service.zoe_movement_snapshot = kept
    service.view_snapshot = {}
    HelicopterService.empty_ride_fields(service)
    assert_equal(service.view_snapshot, nil, "the fields of the ride are emptied")
    assert_equal(service.zoe_movement_snapshot, kept,
        "the unconsumed walking values are kept for the next ride")

    -- 착지 보조와 하차 프로브 연쇄는 액터 스코프 토큰으로 예약해야 한다.
    -- 전투 타깃 스코프 토큰(make_token)이면 공중 전투 중 타깃이 죽거나
    -- 바뀌는 순간 예약이 조용히 버려져 연쇄가 영구 중단된다 — 정확히 그
    -- 상황을 고치려는 장치가 그 상황에서 죽는다 (2026-08-17 리뷰).
    for _, chain in ipairs({
        "schedule_landing_step",
        "watch_weapon_after_ride",
    }) do
        local body = helicopter_source.method(chain)
        assert_true(body:find("make_actor_token", 1, true) ~= nil,
            chain .. " schedules with an actor-scoped token")
        assert_true(body:find("root:make_token(", 1, true) == nil,
            chain .. " must not use a combat-target-scoped token")
    end
end

io.write(
    "P3_HELICOPTER_FLIGHT_SNAPSHOT_TEST PASS ",
    "snapshot_overwrite_guarded=true restore_reacquires_static=true ",
    "fly_contamination_sanitized=true finish_keeps_unconsumed_snapshot=true\n"
)
