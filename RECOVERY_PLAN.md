# ZoeSupportFire Recovery Plan

## 1. Product contract

The mod is complete only when these three promises are independently reliable:

1. Zoe becomes a stronger combat companion.
2. Zoe selects and uses several weapons according to the combat situation without attacking neutral/friendly actors.
3. Zoe's partner skill explicitly calls a helicopter that can support combat and can be boarded and controlled by the player.

Incidental behavior in the current script is not a requirement. In particular, automatic helicopter spawning on any combat target, unconditional auto-revive, and hidden experimental animation routes must not be preserved unless they are explicitly accepted as product behavior.

Initial release scope: single-player / host only. Multiplayer replication is a later milestone.

## 2. Confirmed blockers in the current `main.lua`

- The file is 6,493 lines and approximately 194 KB.
- A Lua 5.4 syntax/load check fails near line 5763 with `too many local variables (limit is 200) in main function`. The current chunk may fail before any mod logic runs.
- The file contains roughly 159 function definitions, 104 distinct `state.*` fields, and 251 `pcall` calls. This is too much mutable behavior for one chunk and makes silent failure likely.
- These local functions are defined but never called:
  - `get_player_anim_instance`
  - `play_one_hand_hanging_pose`
  - `stop_one_hand_hanging_pose`
  - `is_one_hand_hanging_pose_playing`
  - `maintain_one_hand_hanging_pose`
  - `register_mounted_missile_key`
  - `register_mounted_primary_fire_hook`
  - `register_mounted_gliding_query_hooks`
  - `register_mounted_animation_update_hook`
- Four registration flags are implicit globals rather than declared locals:
  - `mounted_missile_key_registered`
  - `mounted_primary_fire_hook_registered`
  - `mounted_gliding_query_hooks_registered`
  - `mounted_animation_update_hook_registered`
- All current calls to `apply_visible_native_state` pass `restart_action=false`, leaving the documented native action-graph restart route unused.
- `support_ready` is set to true even when partner-skill or tactical initialization is unavailable.
- `maintain_support_helicopter` automatically spawns a helicopter whenever a valid combat target exists. This conflicts with an explicit partner-skill call contract.
- Native combat commands and manual Lua weapon generation/aim/fire run concurrently. There is no single owner of combat actions.
- Weapon generation, burst completion, reload completion, and boarding rely on fixed delays rather than observable completion conditions.
- The helicopter is a hostile boss actor that is spawned and then forcibly neutralized, hidden, teleported, and stripped of native behavior. This is a fragile prototype, not a stable final architecture.

## 3. Required architecture

`main.lua` must become a boot file only and should stay below 150 lines.

Recommended structure:

```text
Scripts/
  main.lua
  zsf/
    config.lua
    log.lua
    result.lua
    runtime.lua
    hook_registry.lua
    capabilities.lua
    ue.lua
    zoe_registry.lua
    diagnostics.lua
    combat/
      state.lua
      targeting.lua
      safety.lua
      weapon_policy.lua
      controller.lua
    helicopter/
      state.lua
      actor.lua
      support.lua
      input.lua
      camera.lua
      mount.lua
  tests/
    run.lua
    mock_ue4ss.lua
    test_weapon_policy.lua
    test_combat_state.lua
    test_helicopter_state.lua
    test_runtime_teardown.lua
```

Rules:

- No implicit globals. The only allowed project global is one versioned runtime root such as `_G.ZoeSupportFireRuntime`.
- All hooks and delayed handles go through registries and are cleaned up by one idempotent `teardown()`.
- No raw mode strings outside their state-machine module.
- No raw `pcall` outside a small wrapper that returns a structured result and emits a rate-limited diagnostic event.
- Every asynchronous callback validates `runtime generation`, `actor generation`, and `action id` before touching a UObject.
- All UObject capability assumptions are probed at startup and reported as PASS/FAIL/OPTIONAL.
- Pure decisions must be separated from UObject calls so they can be unit-tested without the game.

## 4. State machines

### 4.1 Zoe combat

Use one exclusive action owner.

```text
DORMANT
  -> READY
  -> ACQUIRE_TARGET
  -> MOVE_OR_AIM
  -> SWITCH_WEAPON
  -> FIRE
  -> RELOAD
  -> RECOVER
  -> READY
```

Special actions (`MISSILE_LAUNCHER`, `DODGE`) are exclusive states, not boolean flags layered on top of another action. A transition cancels the previous action token.

Recommended policy:

- Native AI may own target acquisition and pathing.
- The custom combat controller owns weapon switching and special-weapon firing while active. Palworld native AI owns assault-rifle firing.
- Never let both native attack execution and manual trigger control fire the same weapon at the same time.
- P2 weapon selection uses only the assault rifle and multi-guided missile launcher. A newly validated combat target requests the missile first; native AI owns assault-rifle fire between missile actions. Grenade, shotgun, and sniper weapon requests are disabled.
- Start an internal absolute cooldown of exactly 10 seconds when the automatic missile action is reserved. After expiry, a still-valid safe combat target may request the next missile action.
- Explosive actions use the selected enemy without ally/neutral proximity,
  self-distance, line-of-sight, trajectory, projectile-path, or impact-region gates.
- Each hit on deployed Zoe independently samples a 50% pre-damage dodge. A
  successful sample must observe native rolling before zeroing the hit and must
  spawn an NPC frag-grenade bullet near Zoe toward the attacker.

### 4.2 Helicopter

```text
ABSENT
  -> CALLED
  -> APPROACHING
  -> WAITING
  -> SUPPORTING
  -> BOARDING
  -> MOUNTED
  -> DISMOUNTING
  -> DEPARTING
  -> ABSENT
```

Every state has:

- allowed incoming transitions;
- allowed outgoing transitions;
- entry action;
- tick action;
- exit action;
- timeout;
- failure recovery action.

Recommended partner-skill contract:

- Helicopter absent: partner skill calls it.
- Helicopter present and player not mounted: partner skill starts boarding.
- Player mounted: partner skill dismounts.
- Combat must not auto-spawn the helicopter unless `auto_call_in_combat=true` is an explicit configuration option.

## 5. Helicopter implementation decision

### Preferred final implementation

Create a dedicated safe helicopter Blueprint/Pak actor, for example `BP_ZSF_Helicopter_C`.

The Blueprint should own:

- movement and collision;
- mesh and rotor animation;
- camera/spring arm;
- weapon components;
- seat or passenger attachment point;
- state events exposed to Lua;
- cleanup and optional replication.

Lua should own:

- Zoe/partner-skill discovery;
- call/recall orchestration;
- validated target selection;
- transition commands;
- diagnostics.

### Temporary fallback

The existing `BP_CombatHeli_C` adapter may be retained only as a short-lived compatibility spike. It must not be declared production-ready until repeated tests prove that it never exposes boss UI, hostile AI, player-targeting projectiles, stale actors, or world-transition crashes.

Teleporting an actor every 50 ms with collision and replication disabled is acceptable for a prototype, but not the quality target. Prefer Blueprint movement or a movement component.

## 6. Milestones and gates

### P0 — Make the mod loadable and observable

Deliverables:

- Split the monolith into modules.
- `main.lua` boot only.
- Lua 5.4 syntax check for every file.
- Hook/timer registries and idempotent teardown.
- Structured logging and startup capability report.
- Feature flags; only baseline Zoe detection enabled.
- Remove or quarantine dead animation and unregistered hook experiments.
- Mock UE4SS bootstrap test that loads, tears down, and reloads twice.

Gate:

- All Lua files parse.
- No implicit project globals.
- No duplicate hook/timer after two mock reloads.
- Missing optional assets do not crash startup.

### P1 — Stable Zoe lifecycle and target safety

Deliverables:

- Manual summon/recall detection.
- Stable actor replacement handling.
- Valid enemy target acquisition only.
- Assault-rifle baseline only.
- Developer commands: `zsf.status`, `zsf.reset`, `zsf.dumpcaps`.

Gate:

- 20 summon/recall cycles with no stuck state or duplicate controller.
- Neutral/friendly actors are never attacked in the target-safety matrix.
- Fast travel, world reload, Zoe death, and mod reload all return to a clean state.

### P2 — Weapon director

Current P2 weapon policy:

1. use only the assault rifle and the verified `BP_MultiGuidedMissileLauncher_NPC` (`EPalWeaponType::MissileLauncher(14)`);
2. when combat first exposes a validated safe enemy target and the internal cooldown is ready, reserve the missile as Zoe's first custom weapon action;
3. in the `AttackForEnemy` pre-hook, after the initial enemy target is validated, reserve the verified multi-guided launcher immediately and pulse it once per observed shot at a 450 ms cadence until exactly four missile shots are observed;
4. do not re-evaluate target identity, death, angle, or path after the first observed shot;
5. start a 10-second internal cooldown when the missile action is reserved, restore the assault rifle afterward, and automatically request the next safe missile action when the cooldown expires;
6. leave assault-rifle firing and accuracy entirely to Palworld native AI;
7. do not add or modify active skills, learned skills, equipped skill slots, PalSchema data, or save data;
8. disable grenade, shotgun, and sniper weapon selection and firing;
9. observe Zoe-owned ordinary companion target-search and attack-command boundaries (plus the NPC-follow boundary) so native AI combat can start the first missile action without active-skill or save-data changes.
10. at the Zoe-owned attack-command post-boundary, synchronously reserve the missile transition; if native assault fire has started, release its trigger and re-observe the quiet state before changing weapons;
11. independently sample every incoming hit at 50%; on success, preempt other action owners, observe `RollingAction(14)`, ignore that hit, and directly launch an NPC frag-grenade bullet from near Zoe toward the attacker.

Gate for each weapon:

- deterministic selection in unit tests;
- one active action only;
- completion is observed or bounded by a timeout with recovery;
- exact 10-second cooldown deadline from automatic missile reservation and no overlapping actions;
- exactly four observed missile shots per action, one trigger pull/release per observed shot;
- zero grenade generation or firing from default AI;
- the first safe custom weapon action at combat start is the missile volley;
- cooldown expiry automatically permits another safe missile action;
- no active-skill hook, Waza interruption, skill-list injection, PalSchema dependency, or save mutation;
- no custom friendly-fire override or blast-radius selection block;
- no explosive ally/neutral, self-distance, trajectory, projectile-path, or
  impact-region gate;
- 50% dodge selection occurs before damage mutation, and only an observed
  rolling action may zero damage and launch the counter grenade;
- target death or target-route loss before the first shot cancels safely; after the first observed shot, the accepted 450 ms pulse-driven four-shot volley completes without further target checks.

### P3 — Partner-skill helicopter support, no mounting

Deliverables:

- Partner skill explicitly calls/recalls helicopter.
- Helicopter approaches, supports, and departs.
- No automatic combat spawn by default.
- No boss health/warning UI.
- No hostile autonomous targeting.
- No unsafe projectile class.

Gate:

- 20 call/depart cycles.
- Call with no target, during combat, after target death, and during world transition.
- Zero leaked helicopter actors after reset/recall/reload.

### P4 — Player-controlled mounting

Deliverables:

- Boarding, mounted flight, camera, aim, fire, missile, dismount.
- One input path for each action.
- Camera-ray aiming; target lock may be optional but must be visible and predictable.
- Restore player control, camera, collision, movement mode, and Zoe state on every exit path.

Gate:

- 20 board/dismount cycles.
- Dismount on ground and in air.
- Zoe recall, player death, target death, mod reload, and world transition while mounted.
- No input lock, invisible player, broken camera, or stale movement mode after recovery.

### P5 — Release hardening

- 30-minute combat soak.
- 10 hot reloads.
- Performance counters and rate-limited logs.
- Save/load and title/world transitions.
- Packaging/dependency validation for Lua and native Pak assets.
- Release notes and known limitations.

## 7. Diagnostics required for non-programmer QA

Emit machine-readable events, for example:

```text
ZSF|INFO|event=state_transition|system=helicopter|from=CALLED|to=APPROACHING|reason=partner_skill
ZSF|INFO|event=weapon_select|weapon=shotgun|distance_m=8.4|reason=close_range
ZSF|WARN|event=action_timeout|action=weapon_switch|elapsed_ms=2000|recovered=true
ZSF|ERROR|event=ue_call_failed|operation=SpawnActor|class=BP_ZSF_Helicopter_C|error=...
```

`zsf.status` should print:

- runtime generation;
- Zoe actor address and lifecycle state;
- current target and safety verdict;
- current weapon/action/action id;
- helicopter actor and state;
- active hooks and delayed actions;
- last error code.

Missing evidence is never a PASS.

## 8. Codex audit prompt — run this first, plan only

```text
You are the lead engineer auditing a Palworld UE4SS Lua/Pak mod named ZoeSupportFire.

Read AGENTS.md, RECOVERY_PLAN.md, TEST_MATRIX.md, the entire repository, UE4SS logs, and any native Pak/Blueprint source or asset manifests available. The intended product is:
1) Zoe is a strong but safe combat companion;
2) she selects multiple weapons according to the situation;
3) her partner skill explicitly calls a combat helicopter;
4) the player can board and control that helicopter.

Do not edit any files in this task.

First reproduce the Lua load/parsing result with a Lua 5.4-compatible syntax check. Confirm or refute the known `too many local variables` blocker. Then map the current implementation by subsystem: boot/runtime, Zoe lifecycle, targeting, weapon control, helicopter support, mount/input/camera, hooks/timers, native Pak dependencies, teardown, and diagnostics.

Produce a written implementation plan only. It must:
- distinguish confirmed defects from hypotheses requiring in-game evidence;
- identify dead/unregistered code, implicit globals, duplicate control paths, unsafe asynchronous callbacks, swallowed errors, fixed-delay races, and lifecycle leaks;
- define the module split and public interfaces;
- define the combat and helicopter state machines and allowed transitions;
- define P0-P5 milestones with exact acceptance tests;
- state what behavior will intentionally be removed or deferred;
- identify any requirement that cannot be made robust in Lua alone and should move to a custom Blueprint/Pak or C++ layer;
- list the minimum logs/videos/assets needed from the user for unresolved runtime questions.

Do not propose a one-pass rewrite. Do not claim a feature is fixed without runnable evidence. End with the exact files you would change in P0 and the commands/tests you would run, but make no changes yet.
```

## 9. Codex implementation prompt — P0 only

```text
Implement P0 from RECOVERY_PLAN.md only. Do not implement weapon expansion, helicopter behavior, or mounting yet.

Requirements:
- preserve a backup/tag of the current implementation;
- split the script into modules so every Lua file passes a Lua 5.4 syntax check;
- keep main.lua under 150 lines;
- add one runtime root, hook registry, delayed-action registry, capability report, structured logger, feature flags, and idempotent teardown;
- add a dependency-free mock UE4SS test harness that can load -> teardown -> reload the mod twice;
- quarantine dead experimental code rather than silently wiring it into production;
- eliminate implicit project globals;
- add zsf.status, zsf.reset, and zsf.dumpcaps development commands when the API is available;
- do not change intended gameplay behavior beyond what is necessary to make startup and lifecycle safe.

Before finishing, run all syntax and mock tests. Then run a separate review pass against the uncommitted diff. Report:
1) changed files;
2) commands and full results;
3) remaining risks;
4) explicit evidence that no P1-P5 behavior was implemented accidentally.
```
