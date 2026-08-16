package.path = "./?.lua;./?/init.lua;" .. package.path

local Result = require("zsf.result")
local UE = require("zsf.ue")
local WeaponDirector = require("zsf.combat.weapon_director")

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

local launcher = {
    bSalvoActive_Zoe = false,
    SalvoRemaining_Zoe = 0,
    SalvoShotsFired_Zoe = 0,
    bSalvoAwaitingShot_Zoe = false,
    bSalvoFailed_Zoe = false,
}
function launcher:IsValid()
    return true
end
function launcher:GetAddress()
    return 5101
end
function launcher:GetFullName()
    return "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C /Mock/Launcher"
end
local preparation = {}
function preparation:discover_components()
    return Result.ok(true, "components_ready", "test")
end
function preparation:read_shooter_weapon()
    return Result.ok({
        address = "5101",
        identity = { status = "MISSILE_LAUNCHER" },
        object = launcher,
        status = "PRESENT",
    }, "weapon_ready", "test")
end

local logger = {}
function logger:emit() end
function logger:result() end

local root = {}
local director = WeaponDirector.new(
    root,
    UE.new({}),
    logger,
    preparation,
    nil,
    function()
        return 1000
    end
)
local context = { zoe_actor = {} }
local state = root.weapon_director
state.native_missile_initial_bullets = 4
state.native_missile_weapon_address = "5101"

local waiting = director:observe_native_missile_magazine(context)
assert_true(waiting.ok, "weapon Blueprint salvo observation")
assert_equal(waiting.value, 1, "an unstarted trigger remains pending")
assert_equal(waiting.code, "weapon_blueprint_salvo_waiting_for_trigger",
    "the observer never starts the salvo itself")

state.native_missile_last_bullets = 4
launcher.bSalvoActive_Zoe = true
launcher.SalvoRemaining_Zoe = 3
launcher.SalvoShotsFired_Zoe = 1
local fired = director:observe_native_missile_magazine(context)
assert_true(fired.ok, "weapon Blueprint salvo started")
assert_equal(fired.value, 3, "three delayed weapon-owned shots remain")
assert_equal(fired.code, "weapon_blueprint_salvo_active",
    "the concrete launcher owns the sequence")
assert_equal(state.native_missile_last_bullets, 3,
    "the observer records only the Blueprint state")

fired = director:observe_native_missile_magazine(context)
assert_equal(state.native_missile_last_bullets, 3,
    "an unchanged state never invents a shot")

launcher.bSalvoActive_Zoe = false
launcher.SalvoRemaining_Zoe = 0
launcher.SalvoShotsFired_Zoe = 4
local completed = director:observe_native_missile_magazine(context)
assert_true(completed.ok, "weapon-owned salvo completion observation")
assert_equal(completed.value, 0, "the four-shot sequence completed")
assert_equal(completed.code, "weapon_blueprint_salvo_completed",
    "completion comes from the concrete launcher state")

state.native_missile_initial_bullets = 4
state.native_missile_last_bullets = 4
launcher.bSalvoActive_Zoe = false
launcher.SalvoRemaining_Zoe = 4
launcher.SalvoShotsFired_Zoe = 0
launcher.bSalvoAwaitingShot_Zoe = true
local elapsed = director:observe_native_missile_magazine(context)
assert_equal(elapsed.code, "weapon_blueprint_salvo_active",
    "a silent trigger is never counted as an actual shot")
launcher.bSalvoActive_Zoe = false
launcher.bSalvoAwaitingShot_Zoe = false
launcher.bSalvoFailed_Zoe = true
local failed = director:observe_native_missile_magazine(context)
assert_equal(failed.ok, false,
    "bounded silent-trigger failure is explicit")
assert_equal(failed.code, "weapon_blueprint_salvo_failed",
    "bounded failure cannot masquerade as completion")

local atomic_launcher = {
    bSalvoActive_Zoe = true,
    SalvoRemaining_Zoe = 2,
    SalvoShotsFired_Zoe = 2,
    bSalvoAwaitingShot_Zoe = false,
    bSalvoFailed_Zoe = false,
}
function atomic_launcher:IsValid()
    return true
end
function atomic_launcher:GetAddress()
    return 6101
end
function atomic_launcher:GetFullName()
    return "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C /Mock/AtomicLauncher"
end

local atomic_preparation = {}
function atomic_preparation:discover_components()
    return Result.ok(true, "components_ready", "test")
end
function atomic_preparation:read_shooter_weapon()
    return Result.ok({
        address = "6101",
        identity = { status = "MISSILE_LAUNCHER" },
        object = atomic_launcher,
        status = "PRESENT",
    }, "weapon_ready", "test")
end
function atomic_preparation:inspect_context()
    return Result.ok({
        current_identity = "MISSILE_LAUNCHER",
        shooter = { status = "PRESENT" },
    }, "weapon_context_ready", "test")
end

local atomic_root = {
    active = true,
    weapon_action = { owner_count = 0 },
    zoe = {
        deployment_active = true,
        deployment_baseline_committed = true,
        state = "PARTY_ZOE_DEPLOYED",
    },
}
local atomic_director = WeaponDirector.new(
    atomic_root,
    UE.new({}),
    logger,
    atomic_preparation,
    nil,
    function()
        return 1000
    end
)
atomic_director.active = true
local atomic_state = atomic_root.weapon_director
atomic_state.state = WeaponDirector.STATES.MISSILE_LAUNCHER_READY
atomic_state.missile_ready_at = 1015
atomic_state.native_missile_initial_bullets = 4
atomic_state.native_missile_last_bullets = 3
atomic_state.native_missile_target_address = "7101"
atomic_state.native_missile_target_presence_epoch = 1
atomic_state.native_missile_weapon_address = "6101"
atomic_director.native_salvo = {
    completed = false,
    failed = false,
}

function atomic_director:target_context()
    return Result.ok({
        alive = false,
        friendly = false,
        hostile = false,
        neutral = false,
        stable = false,
        target = nil,
        target_address = nil,
        target_epoch = nil,
        target_present = false,
        target_presence_epoch = 2,
        target_verdict = "NONE",
        unknown = false,
    }, "target_temporarily_absent", "test")
end

local cooldown_starts = 0
local original_start_cooldown = atomic_director.start_cooldown
function atomic_director:start_cooldown(weapon, now, reason)
    cooldown_starts = cooldown_starts + 1
    return original_start_cooldown(self, weapon, now, reason)
end

local restore_requests = 0
function atomic_director:begin_action()
    restore_requests = restore_requests + 1
    return Result.ok(1, "director_action_started", "test")
end
function atomic_director:process_action()
    return Result.ok(true, "assault_restore_requested", "test")
end

local target_lost_mid_salvo = atomic_director:observe({ zoe_actor = {} })
assert_true(target_lost_mid_salvo.ok,
    "temporary target loss remains a valid in-progress salvo")
assert_equal(target_lost_mid_salvo.code,
    "weapon_event_driven_missile_salvo_active",
    "target loss cannot cancel the event-owned sequence")
assert_equal(atomic_state.state,
    WeaponDirector.STATES.MISSILE_LAUNCHER_READY,
    "the launcher stays equipped until all four shots complete")
assert_equal(cooldown_starts, 0,
    "cooldown does not begin before the fourth shot")
assert_equal(restore_requests, 0,
    "assault restore does not begin with two shots remaining")

atomic_launcher.bSalvoActive_Zoe = false
atomic_launcher.SalvoRemaining_Zoe = 0
atomic_launcher.SalvoShotsFired_Zoe = 4
atomic_director.native_salvo.completed = true
local target_lost_after_salvo = atomic_director:observe({ zoe_actor = {} })
assert_true(target_lost_after_salvo.ok,
    "the completed salvo enters assault restore")
assert_equal(cooldown_starts, 1,
    "cooldown begins exactly once after the fourth shot")
assert_equal(restore_requests, 1,
    "assault restore begins exactly once after the fourth shot")

io.write("P2_WEAPON_BLUEPRINT_SALVO_TEST PASS atomic_target_loss=true\n")
