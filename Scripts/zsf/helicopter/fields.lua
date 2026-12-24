-- How long each field of the service lives: one ride, one deployment of Zoe, or one world.
-- This is the only list. It makes the service and it empties the fields again.
local STATES = require("zsf.helicopter.constants").STATES

local Fields = {}

-- Marks a field that starts as nil.
local EMPTY = {}

-- From the summon of the helicopter until it is gone again.
local function ride()
    return {
        approach_started_at = EMPTY,
        boarding_destination = EMPTY,
        boarding_weapon_wait_signature = EMPTY,
        clearance_repositioned = false,
        context_actor_generation = EMPTY,
        context_deployment_serial = EMPTY,
        controller_actor = EMPTY,
        dismount_attempts = 0,
        dismount_contained = false,
        dismount_next_state = EMPTY,
        dismount_reason = EMPTY,
        destroyed_visual_until = EMPTY,
        helicopter_actor = EMPTY,
        helicopter_body_material = EMPTY,
        helicopter_visual = EMPTY,
        last_distance = EMPTY,
        last_progress_at = EMPTY,
        last_tick_clock = EMPTY,
        machinegun_failure = EMPTY,
        mounted_camera_booms = {},
        mounted_camera_framing_active = false,
        mounted_damage_mode = EMPTY,
        mounted_damage_reaction_lease = EMPTY,
        mounted_session = EMPTY,
        movement = EMPTY,
        native_getoff_transaction = EMPTY,
        native_ride_lost_since = EMPTY,
        next_context_check_at = 0.0,
        next_dismount_retry_at = 0.0,
        next_health_check_at = 0.0,
        next_mounted_combat_context_refresh_at = 0.0,
        pending_boarding = EMPTY,
        player_parameter = EMPTY,
        player_visual_snapshot = EMPTY,
        ride_aim_speed_rate_snapshot = EMPTY,
        ride_marker = EMPTY,
        ride_marker_created = false,
        rider_component = EMPTY,
        session_deployment_serial = EMPTY,
        session_token = EMPTY,
        static_parameter = EMPTY,
        view_snapshot = EMPTY,
        zoe_parameter = EMPTY,
        zoe_receive_damage_rate_snapshot = EMPTY,
        zoe_state_snapshot = EMPTY,
        zoe_visual_snapshot = EMPTY,
    }
end

-- Until Zoe is recalled. Everything found or made for her and for the player during that time.
-- zoe_movement_snapshot outlives a ride on purpose: when her walking values could not be put
-- back at the end of a ride, it is the only record of them and the next ride uses it.
local function deployment()
    return {
        ak_gameplay_statics = EMPTY,
        bullet_creator = EMPTY,
        component_class_cache = {},
        gameplay_statics = EMPTY,
        gun_fire = EMPTY,
        gun_jammed = false,
        helicopter_animation = EMPTY,
        helicopter_skeletal_mesh = EMPTY,
        input_keys = {},
        key_mappings = {},
        kismet_system = EMPTY,
        landing_assist_active = EMPTY,
        last_mounted_interact_dispatch_target = EMPTY,
        machinegun_static_mesh = EMPTY,
        mounted_interact_cleared_flags = EMPTY,
        mounted_interact_cycle = EMPTY,
        mounted_interact_dispatch_active = false,
        mounted_machinegun_aim_mesh = EMPTY,
        mounted_machinegun_component = EMPTY,
        mounted_machinegun_sound_actor = EMPTY,
        mounted_machinegun_sound_events = {},
        mounted_machinegun_sound_playing = false,
        mounted_machinegun_sound_playing_id = EMPTY,
        mounted_native_interact_seen = false,
        mounted_player_name = EMPTY,
        native_ride_lifecycle_transition_depth = 0,
        next_map_heading_probe_log_at = 0.0,
        next_map_info_probe_at = 0.0,
        next_mounted_interact_census_at = 0.0,
        next_mounted_interact_enable_check_at = 0.0,
        next_rocket_muzzle_index = 1,
        pal_game_setting = EMPTY,
        pal_utility = EMPTY,
        partner_component = EMPTY,
        partner_component_class = EMPTY,
        partner_component_class_generation = EMPTY,
        partner_component_created = false,
        partner_component_deployment_active = EMPTY,
        partner_component_recovery_key = EMPTY,
        partner_component_retry_actor_generation = EMPTY,
        partner_component_retry_after = 0.0,
        partner_component_retry_deployment_serial = EMPTY,
        partner_component_verified = false,
        partner_hold_armed = false,
        partner_hold_consumed = false,
        partner_hold_cycle_active = false,
        partner_interaction_latched = false,
        partner_panel_stale = false,
        partner_toggle_ui_active = false,
        pawn_heading_sync = EMPTY,
        pending_native_partner_request = EMPTY,
        player = EMPTY,
        player_controller = EMPTY,
        player_interact_component = EMPTY,
        player_interact_sphere = EMPTY,
        post_dismount_reboard_lease = EMPTY,
        propeller_actor = EMPTY,
        propeller_event = EMPTY,
        propeller_playing_id = EMPTY,
        proxy_class = EMPTY,
        proxy_class_generation = EMPTY,
        proxy_cleanup_actor = EMPTY,
        proxy_cleanup_attempts = 0,
        proxy_cleanup_pending = false,
        proxy_cleanup_release_tick = 0,
        proxy_spawn_in_progress_token = EMPTY,
        recalled_while_riding = false,
        resummon_request = EMPTY,
        retirement_ticks = 0,
        retiring = false,
        rocket_projectile_class = EMPTY,
        rocket_weapon = EMPTY,
        stopped_components = {},
        visual_restore_blocked = false,
        zoe = EMPTY,
        zoe_camera_collision_snapshot = EMPTY,
        zoe_helicopter_body_texture = EMPTY,
        zoe_interact_component = EMPTY,
        zoe_movement_snapshot = EMPTY,
    }
end

-- Until the map changes or the service is cleared. forget_deployment keeps these: the visibility
-- passes and the map icon, which may still be running, and what is known about the partner
-- component, which stays on Zoe's actor. So does the block of a weapon that could not be released.
local function world()
    return {
        blocked_weapons = { player = {}, zoe = {} },
        character_visual_restore_contexts = {},
        map_icon_local_restore_context = EMPTY,
        map_icon_widget_hook_last_fired_at = EMPTY,
        partner_component_add_attempted = false,
        partner_component_add_attempted_keys = {},
        partner_component_add_mutation_key = EMPTY,
        partner_predeploy_actor_address = EMPTY,
        partner_predeploy_actor_generation = EMPTY,
        partner_predeploy_attempts = 0,
        partner_predeploy_component_address = EMPTY,
        partner_predeploy_epoch_key = EMPTY,
        partner_predeploy_primary_handle = EMPTY,
        partner_predeploy_ready = false,
        partner_predeploy_runtime_generation = EMPTY,
        partner_predeploy_success_key = EMPTY,
        partner_preparation = EMPTY,
        player_visual_restore_snapshot = EMPTY,
        recalled = false,
        zoe_visual_restore_snapshot = EMPTY,
    }
end

-- The part of root.helicopter that says how the current deployment is doing.
local function published()
    return {
        active = false,
        mounted_machinegun_sound_playing = false,
        partner_skill_ready = false,
        state = STATES.ABSENT,
    }
end

local function empty(owner, fields)
    for name, value in pairs(fields) do
        if value == EMPTY then value = nil end
        owner[name] = value
    end
end

function Fields:empty_ride_fields()
    empty(self, ride())
end

function Fields:empty_deployment_fields()
    empty(self, ride())
    empty(self, deployment())
end

function Fields:empty_world_fields()
    empty(self, ride())
    empty(self, deployment())
    empty(self, world())
end

function Fields:empty_published_fields(reason)
    empty(self.root.helicopter, published())
end

return Fields
