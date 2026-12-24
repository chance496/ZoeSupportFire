package.path = "./?.lua;./?/init.lua;" .. package.path
local Counter = require("zsf.combat.dodge_counter")
local UserConfig = require("zsf.user_config")
local root = {
    active = true,
    dodge_counter = { active = true },
    zoe = { deployment_active = true, actor_address = "10" },
    helicopter_service = { active = true, state = "MOUNTED",
        mounted_damage_mode = "native_bridge",
        mounted_session = { player_address = "20" } },
}
root.user_config = UserConfig.new(root, {})
local counter = setmetatable({ root = root }, { __index = Counter })
local function route(address) return counter:native_damage_route_v2(address) end
assert(route(10) == 2 and route(20) == 0, "existing defaults")
root.user_config:adopt_values({ helicopter_zoe_damage_reduction = "0.8",
    helicopter_player_damage_reduction = "0.3" })
assert(route(10) == 1020 and route(20) == 2070, "independent live settings")
assert(route(30) == 0, "foreign actor untouched")
root.user_config:adopt_values({ helicopter_zoe_damage_reduction = 5,
    helicopter_player_damage_reduction = -1 })
assert(route(10) == 1000 and route(20) == 0, "clamp and full absorption")
root.user_config:adopt_values({ helicopter_zoe_damage_reduction = 0,
    helicopter_player_damage_reduction = 1 })
assert(route(10) == 1100 and route(20) == 2000, "zero and full reduction")
root.helicopter_service.state = "DISMOUNTING"
assert(route(10) == 1 and route(20) == 0, "dismount restores ordinary routes")
root.helicopter_service.state = "MOUNTED"
root.helicopter_service.mounted_session = nil
assert(route(20) == 0, "retired player session")
root.active = false
assert(route(10) == 0 and route(20) == 0, "retired runtime")
io.write("MOUNTED_DAMAGE_OPTIONS PASS defaults live independent bounds retirement\n")
