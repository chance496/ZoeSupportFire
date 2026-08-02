package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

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
    "Scripts/zsf/combat/fire_audit_state.lua",
    "Scripts/zsf/combat/shot_evidence.lua",
    "Scripts/zsf/combat/trigger_audit.lua",
}

for _, path in ipairs(removed_modules) do
    assert_equal(file_exists(path), false, "obsolete production module: " .. path)
end

for _, path in ipairs({
    "Scripts/zsf/bootstrap.lua",
    "Scripts/zsf/runtime.lua",
}) do
    local content = read_file(path)
    for _, token in ipairs({
        "fire_audit_state",
        "shot_evidence",
        "trigger_audit",
    }) do
        assert_equal(
            content:find(token, 1, true),
            nil,
            "obsolete import: " .. path .. ":" .. token
        )
    end
end

io.write(
    "P1C0_OBSOLETE_SENTINEL PASS ",
    "legacy_audit_execution_removed=true removed_modules_absent=3 ",
    "production_imports_absent=true production_behavior_exercised=false\n"
)
