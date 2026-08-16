package.path = "./?.lua;./?/init.lua;" .. package.path

local suites = {
    "tests/p2_tactical_weapon_policy_test.lua",
    "tests/p2_automatic_missile_interval_test.lua",
    "tests/p2_actual_missile_salvo_test.lua",
    "tests/p2_native_missile_window_test.lua",
    "tests/p2_assault_restore_reload_retry_test.lua",
}

for _, path in ipairs(suites) do
    local chunk, load_error = loadfile(path)
    if chunk == nil then
        error("unable to load " .. path .. ": " .. tostring(load_error))
    end
    chunk()
end

io.write(
    "P2_INTEGRATED_WEAPON_DIRECTOR_TEST PASS ",
    "automatic_interval_seconds=15 ",
    "firing_owner=weapon_blueprint ",
    "actual_rounds_consumed=4 ",
    "assault_restore=true\n"
)
