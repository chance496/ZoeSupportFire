package.path = "./?.lua;./?/init.lua;" .. package.path

local Helicopter = require("zsf.helicopter.service")
local Result = require("zsf.result")
local UE = require("zsf.ue")

local function object(address)
    return {
        IsValid = function() return true end,
        GetAddress = function() return address end,
    }
end

local function expired_object()
    local lookups = 0
    local value = setmetatable({ IsValid = function() return false end }, {
        __index = function(_, key)
            lookups = lookups + 1
            error("retired UObject reflection: " .. tostring(key))
        end,
    })
    return value, function() return lookups end
end

local function fixture()
    local root = { active = true, runtime_generation = 1,
        actor_generation = 1, deployment_serial = 1 }
    local service = Helicopter.new(root, UE.new({}),
        { emit = function() end, result = function() end }, {}, {})
    service.active, service.user_enabled = true, true
    service.player_controller = object("controller")
    service.clock_now = function() return 10 end
    service.record_map_icon_probe = function(self, reason) self.probe = reason end
    service.mounted_map_heading = function() return nil end
    return service, root
end

local cases = 0
for _, wrapped in ipairs({ false, true }) do
    local service = fixture()
    service.state = Helicopter.STATES.MOUNTED
    local state, lookups = expired_object()
    local parameter = wrapped and { get = function() return state end } or state
    service:on_player_map_info(parameter, {})
    assert(lookups() == 0, "map identity must not reflect an expired PlayerState")
    assert(service.probe == "info_not_local_confirmed",
        "an expired PlayerState must preserve the unconfirmed map policy")
    cases = cases + 1
end

local function prepare_boarding(service, root)
    service.player, service.zoe = object("player"), object("zoe")
    service.rider_component, service.ride_marker = object("rider"), object("marker")
    service.state = Helicopter.STATES.BOARDING
    service.pending_boarding = { marker = service.ride_marker,
        static_parameter = { MovementType = 1 } }
    service.mounted_session = {
        phase = Helicopter.STATES.BOARDING, serial = 1,
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        player_address = "player", zoe_address = "zoe",
        rider_address = "rider", marker_address = "marker",
    }
    -- Keep the real confirmation/name-read function; isolate unrelated Ride,
    -- weapon and visual operations from this PlayerState lifetime regression.
    for _, name in ipairs({ "mounted_rider_state", "observe_native_ride_target_override",
        "sync_mounted_pawn_heading", "suspend_mounted_zoe_mesh_tick",
        "suppress_mounted_ai_action_component_tick", "suppress_mounted_partner_component_tick",
        "try_prepare_mounted_combat_context", "observe_mounted_control_ownership",
        "apply_mounted_aim_speed_override", "request_boarding_voice",
        "clear_mounted_interact_disable_flags" }) do
        service[name] = function() return true end
    end
    service.set_bp_state = function(self, state) self.state = state end
    service.refresh_mounted_machinegun_text = function() return Result.ok(true) end
    service.mounted_interact_probe = function() return {} end
end

for _, scenario in ipairs({ "expired_state", "expired_controller", "live_state" }) do
    local service, root = fixture()
    prepare_boarding(service, root)
    local state, lookups = expired_object()
    if scenario == "expired_controller" then
        service.player_controller = state
    elseif scenario == "expired_state" then
        service.player_controller.PlayerState = state
    else
        local live = object("state")
        live.GetPlayerName = function() return "Test Player" end
        service.player_controller.PlayerState = live
    end
    assert(service:confirm_boarding(10), "optional name lookup must preserve a confirmed Ride")
    assert(service.state == Helicopter.STATES.MOUNTED, "boarding remains mounted")
    assert(lookups() == 0, "boarding must not reflect an expired controller or PlayerState")
    assert(service.mounted_player_name == (scenario == "live_state" and "Test Player" or nil),
        "only a live PlayerState supplies the map identity name")
    cases = cases + 1
end

print("PASS p3_helicopter_player_state_test cases=" .. cases
    .. " expired_reflection=0 boarding_preserved=true")
