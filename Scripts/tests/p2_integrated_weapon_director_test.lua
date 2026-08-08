package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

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

local function count_value(values, expected)
    local count = 0
    for _, value in ipairs(values) do
        if value == expected then
            count = count + 1
        end
    end
    return count
end

local function start(options)
    local settings = options or {}
    local activate_native_target = settings.combat == nil
    if activate_native_target then
        settings.combat = {
            candidate_sources = { zoe_native_action = true },
            target_present = false,
        }
    end
    settings.auto_shots_per_pull = settings.auto_shots_per_pull or 4
    local now = 1000
    local api, mock = Mock.new(settings)
    local started = Bootstrap.start({
        api = api,
        clock = function()
            return now
        end,
        environment = {},
        sink = function() end,
    })
    assert_true(started.ok, "integrated startup")
    if activate_native_target then
        for _ = 1, 5 do
            local handle = mock:current_action()
            assert_true(handle ~= nil, "startup observer action")
            assert_true(mock:invoke(handle).ok, "startup observer tick")
        end
        mock:set_target_present(true)
    end
    return started.value, mock, function(seconds)
        now = now + seconds
    end
end

local function tick(root, mock)
    local handle = mock:current_action()
    assert_true(handle ~= nil, "observer action")
    assert_true(mock:invoke(handle).ok, "observer tick")
    assert_true(root:status().weapon_director_owner_count <= 1, "director owner")
    assert_true(root:status().discharge_action_owner_count <= 1, "action owner")
end

local function until_condition(root, mock, maximum, predicate, label)
    for _ = 1, maximum do
        tick(root, mock)
        if predicate() then
            return
        end
    end
    error(label or "condition was not observed")
end

do
    local root, mock, advance = start({ distance_m = 500 })
    until_condition(root, mock, 40, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
            and root:status().discharge_last_terminal_shots_observed == 3
    end, "combat-opening native rocket salvo")
    assert_equal(mock.generated_weapon_types[1], 14, "missile launcher is first generated weapon")
    assert_equal(count_value(mock.generated_weapon_types, 1), 0, "no grenade generation")
    assert_equal(mock.last_generated_weapon_type, 14, "missile launcher type")
    assert_true(
        mock.shooter_weapon:GetFullName():find(
            "BP_ZoeMultiGuidedMissileLauncher_NPC",
            1,
            true
        ) ~= nil,
        "rocket launcher class"
    )
    assert_equal(mock.pull_requests, 3,
        "the same rocket launcher triggers exactly three times")
    assert_equal(count_value(mock.generated_weapon_types, 14), 1,
        "the burst generates exactly one rocket launcher")
    assert_equal(mock.weapon_reload_requests, 2,
        "the same launcher completes two native reload animations")
    assert_equal(root:status().discharge_can_shoot_ready_observations, 3,
        "native CanShoot authorizes exactly three trigger pulls")
    assert_equal(mock.weapon_infinite_write_requests, 0,
        "the launcher magazine mode is never mutated")
    assert_equal(mock.aim_requests, 1,
        "the target is aimed once after weapon switching")
    assert_equal(mock.native_attack_requests, 0,
        "rocket firing has one direct owner and does not restart native fire")
    assert_equal(mock.release_requests, 3,
        "each observed rocket releases before transition")
    assert_true(mock.last_control_rotation ~= nil, "target control rotation applied")
    assert_true(mock.last_target_direction ~= nil, "target direction applied")

    until_condition(root, mock, 18, function()
        return mock.last_generated_weapon_type == 3
            and root:status()
                .weapon_director_assault_restore_animation_completions == 1
            and root:status().weapon_director_state == "EVALUATING"
    end, "native assault restore")
    local status = root:status()
    assert_equal(status.weapon_director_missile_cooldown_seconds, 10, "missile cooldown")
    assert_equal(
        status.weapon_director_assault_restore_animation_completions,
        1,
        "assault-rifle restore animation completes before native resume"
    )
    assert_equal(status.weapon_director_grenade_cooldown_seconds, 0, "grenade disabled")
    local assault = mock.shooter_weapon
    assert_equal(assault.RecoilYawRange, 4.0, "assault yaw untouched")
    assert_equal(assault.RecoilPitchTotalMax, 8.0, "assault pitch untouched")
    assert_equal(assault.RecoilPowerRate, 1.0, "assault recoil untouched")
    assert_equal(assault.IsOverrideTargetRayCastMaxDegree, false, "assault aim untouched")

    advance(9)
    tick(root, mock)
    assert_equal(root:status().weapon_director_missile_cooldown_seconds, 1, "cooldown remaining")
    assert_equal(count_value(mock.generated_weapon_types, 14), 1,
        "no rocket before expiry")
    advance(1)
    for _ = 1, 20 do
        tick(root, mock)
    end
    assert_equal(count_value(mock.generated_weapon_types, 14), 1,
        "cooldown expiry does not redraw a launcher for one target presence")
    assert_true(
        root:status().weapon_director_missile_completed_target_address
            ~= "none",
        "completed target remains latched"
    )
    mock:set_target_address_change_at(mock.target_address_reads + 1, 9202)
    mock:invoke_native_target()
    assert_equal(
        root.combat.selected_target_address,
        "9202",
        "new native target event is accepted"
    )
    until_condition(root, mock, 40, function()
        return count_value(mock.generated_weapon_types, 14) >= 2
    end, "new native target clears completed-salvo latch")
    assert_equal(count_value(mock.generated_weapon_types, 1), 0, "grenade remains removed")
    assert_true(root:teardown("automatic_director").ok, "director teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    until_condition(root, mock, 12, function()
        return root.weapon_action.action_id ~= nil
            and mock.pull_requests == 1
    end, "missile action approved")
    mock:set_missile_projectile_path(false)
    mock:invoke_shot()
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 2
    end, "approved action ignores later safety changes")
    mock:invoke_shot()
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 3
    end, "third same-launcher shot ignores later safety changes")
    mock:invoke_shot()
    until_condition(root, mock, 8, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
    end, "approved action completion")
    assert_equal(
        root:status().discharge_action_last_terminal,
        "COMPLETED",
        "approved action completes without safety recheck"
    )
    assert_equal(mock.pull_requests, 3,
        "approved action uses three direct trigger pulls")
    assert_equal(mock.release_requests, 3,
        "approved action releases all three rockets")
    assert_true(root:teardown("post_approval_safety_change").ok, "safety change teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    until_condition(root, mock, 12, function()
        return root.weapon_action.action_id ~= nil
            and mock.pull_requests == 1
    end, "target-loss rocket action approved")
    mock:invoke_shot()
    mock:set_target_dead(true)
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 2
    end, "accepted salvo continues after first-shot target death")
    mock:invoke_shot()
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 3
    end, "accepted salvo reaches third shot after target death")
    mock:invoke_shot()
    until_condition(root, mock, 35, function()
        return mock.last_generated_weapon_type == 3
            and root:status()
                .weapon_director_assault_restore_animation_completions == 1
    end, "targetless assault-rifle restoration")
    assert_equal(mock.shooter_weapon.WeaponType, 3,
        "assault rifle restores even when the rocket target died")
    assert_equal(mock.native_attack_requests, 0,
        "native assault does not restart against a dead target")
    assert_true(root:teardown("targetless_assault_restore").ok,
        "targetless restore teardown")
end

do
    local root, mock = start({
        distance_m = 500,
        tactical = { missile_projectile_path_clear = false },
    })
    until_condition(root, mock, 40, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
    end, "path evidence does not gate missile")
    assert_equal(mock.pull_requests, 3, "path evidence ignored")
    assert_equal(count_value(mock.generated_weapon_types, 14), 1,
        "one launcher generates all three rockets")
    assert_equal(mock.explosive_trace_requests, 0, "explosive trace gate deleted")
    assert_equal(count_value(mock.generated_weapon_types, 1), 0, "fallback grenade absent")
    assert_true(root:teardown("supplemental_gate_absent").ok, "gate teardown")
end

do
    local root, mock = start({
        auto_shot = false,
        distance_m = 500,
        release_throws = true,
    })
    mock:set_weapon_busy(true, false)
    mock:set_fire_state(true, true, true, true)
    until_condition(root, mock, 8, function()
        return root:status().weapon_director_state == "BLOCKED"
    end, "native assault release failure")
    assert_equal(#mock.generated_weapon_types, 0,
        "release dispatch failure blocks launcher generation")
    assert_equal(
        root.weapon_director.blocked_reason,
        "native_fire_release_failed_before_missile",
        "release failure is explicit"
    )
    assert_true(root:teardown("native_release_failure").ok,
        "native release failure teardown")
end

do
    local root, mock = start({
        auto_shot = false,
        distance_m = 500,
        release_flags_stay_true = true,
    })
    mock:set_weapon_busy(true, false)
    mock:set_fire_state(true, true, true, true)
    until_condition(
        root,
        mock,
        root.weapon_director_service.MAX_NATIVE_QUIET_SAMPLES + 8,
        function()
            return root:status().weapon_director_state == "BLOCKED"
        end,
        "native assault quiet timeout"
    )
    assert_equal(mock.release_requests, 1,
        "stuck native flags do not cause release spam")
    assert_equal(#mock.generated_weapon_types, 0,
        "unproven native quiet blocks launcher generation")
    assert_equal(
        root.weapon_director.blocked_reason,
        "native_fire_quiet_not_observed_before_missile",
        "native quiet timeout is explicit"
    )
    assert_equal(root:status().weapon_director_last_terminal, "TIMED_OUT",
        "native quiet timeout has a timed-out terminal")
    assert_true(root:teardown("native_quiet_timeout").ok,
        "native quiet timeout teardown")
end

do
    local root, mock = start({
        distance_m = 500,
        weapon = {
            weapon_change_evidence_by_type = {
                [3] = { elapsed = 0.0, interp = 0.2, weight = 0.5 },
                [14] = { elapsed = 1.0, interp = 0.2, weight = 1.0 },
            },
        },
    })
    until_condition(root, mock, 80, function()
        return root:status().weapon_director_state == "BLOCKED"
    end, "assault restore animation timeout")
    assert_equal(mock.pull_requests, 3,
        "rocket triple completes before assault restore timeout")
    assert_equal(
        root.weapon_director.blocked_reason,
        "assault_restore_animation_not_completed",
        "assault fire cannot resume over an unfinished weapon switch"
    )
    assert_equal(mock.native_attack_requests, 0,
        "native assault fire is not resumed before its draw animation")
    assert_true(root:teardown("assault_restore_animation_timeout").ok,
        "assault restore timeout teardown")
end

io.write(
    "P2_INTEGRATED_WEAPON_DIRECTOR_TEST PASS automatic_rocket=true first_attack=rocket ",
    "rocket_shot_events=3 direct_trigger_pulls=3 missile_cooldown=10 grenade_generation=0 ",
    "one_salvo_per_target_presence=true transient_reselection_latched=true ",
    "native_assault_control=true assault_properties_untouched=true ",
    "explicit_aim=true explosive_safety_gates_deleted=true ",
    "post_approval_safety_recheck=false launcher_generations=1 native_can_shoot_ready=3 magazine_mutations=0 ",
    "native_quiet_before_swap=true native_release_failure_closed=true native_quiet_timeout=true ",
    "assault_restore_animation_required=true targetless_assault_restore=true ",
    "shotgun_generation=0 sniper_generation=0 owner_max=1\n"
)
