-- P1B 무기 준비(장착 인계) 하니스의 퇴역 감시.
--
-- 2026-08-19 E1' 재설계로 무기 인계 상태공간 자체가 삭제됐다: 소총과
-- CurrentWeapon 은 바닐라 AI 가 영구 단독 소유하고, 미사일은 비장착
-- 직접 생성(zsf.combat.missile_salvo)으로 발사된다. 이 파일은 과거
-- 준비 상태 기계가 배포 경로에 되살아나지 않았음을 검증한다.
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
        "GenerateWeapn",
        "EquipWeapon",
        "ChangeWeapon",
    }) do
        assert_equal(
            content:find(token, 1, true),
            nil,
            "retired weapon-cycle token returned: " .. path .. ":" .. token
        )
    end
end

io.write(
    "P1B_OBSOLETE_SENTINEL PASS ",
    "weapon_handoff_removed=true removed_modules_absent=4 ",
    "production_imports_absent=true rifle_owner=native_ai ",
    "missile_route=unequipped_spawn\n"
)
