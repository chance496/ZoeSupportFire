-- P1B 무기 준비(장착 인계) 하니스의 퇴역 감시.
--
-- 2026-08-19 E1' 재설계가 22-상태 무기 인계 기계를 삭제했고, 2026-08-21
-- E2 재설계(0.7)는 장착 자체를 복권하되 **상태기계 없는** 직선 시퀀스
-- (장착 -> 트리거 1회 -> 복귀 꼬리)로만 허용한다. 이 파일은 과거 준비
-- 상태 기계 모듈이 배포 경로에 되살아나지 않았음을 검증한다. 장착
-- 호출 자체(GenerateWeapn 등)는 missile_salvo.lua 의 살보 창 한정으로
-- 합법이며, 그 짝 맞춤 계약은 릴리스 게이트와 살보 테스트가 집행한다.
-- (run_p1c0.lua 의 퇴역 감시 선례를 따른다.)
package.path = "./?.lua;./?/init.lua;" .. package.path

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function read_file(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read("*a")
    handle:close()
    return content
end

local function file_exists(path)
    local handle = io.open(path, "rb")
    if handle == nil then
        return false
    end
    handle:close()
    return true
end

local removed_modules = {
    "zsf/combat/weapon_preparation.lua",
    "zsf/combat/weapon_state.lua",
    "zsf/combat/weapon_action.lua",
    "zsf/combat/weapon_director.lua",
}

for _, path in ipairs(removed_modules) do
    assert_equal(
        file_exists(path),
        false,
        "retired weapon-cycle module returned: " .. path
    )
end

-- 상태 기계 모듈 임포트는 어디에도 없어야 한다. 무기 변이 호출은
-- missile_salvo.lua 밖(main/bootstrap/runtime)에는 없어야 한다.
for _, path in ipairs({
    "main.lua",
    "zsf/bootstrap.lua",
    "zsf/runtime.lua",
    "zsf/combat/missile_salvo.lua",
}) do
    local content = read_file(path)
    for _, token in ipairs({
        "zsf.combat.weapon_preparation",
        "zsf.combat.weapon_state",
        "zsf.combat.weapon_action",
        "zsf.combat.weapon_director",
    }) do
        assert_equal(
            content:find(token, 1, true),
            nil,
            "retired weapon-cycle token returned: " .. path .. ":" .. token
        )
    end
end

for _, path in ipairs({
    "main.lua",
    "zsf/bootstrap.lua",
    "zsf/runtime.lua",
}) do
    local content = read_file(path)
    for _, token in ipairs({
        "GenerateWeapn",
        "EquipWeapon",
        "ChangeWeapon",
    }) do
        assert_equal(
            content:find(token, 1, true),
            nil,
            "weapon mutation outside the salvo window: "
                .. path .. ":" .. token
        )
    end
end

io.write(
    "P1B_OBSOLETE_SENTINEL PASS ",
    "weapon_handoff_removed=true removed_modules_absent=4 ",
    "production_imports_absent=true rifle_owner=native_ai ",
    "missile_route=equipped_salvo_window\n"
)
