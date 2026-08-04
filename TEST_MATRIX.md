# ZoeSupportFire Test Matrix

## Evidence rules

Each in-game case must record:

- commit/build identifier;
- Palworld version and UE4SS version/build;
- single-player, host, or client;
- clean start or hot reload;
- exact steps;
- expected result;
- observed result;
- relevant `ZSF|...` log lines;
- video timestamp or screenshot when visual behavior matters;
- PASS / FAIL / BLOCKED / UNKNOWN.

Code review alone cannot mark gameplay PASS. Missing log or visual evidence is UNKNOWN.

## A. Static and mock tests

| ID | Test | Expected |
|---|---|---|
| A01 | Parse every Lua file with Lua 5.4-compatible checker | Zero parse errors |
| A02 | Scan for implicit project globals | Zero, except documented runtime root |
| A03 | Load mock UE4SS environment | Startup succeeds and capability report is emitted |
| A04 | Mock load -> teardown -> load twice | No duplicate hooks/timers/states |
| A05 | Teardown called twice | No error and no remaining handles |
| A06 | Unit-test all allowed/forbidden FSM transitions | Deterministic PASS |
| A07 | Unit-test weapon policy boundaries and hysteresis | No threshold thrashing |
| A08 | Unit-test dodge sample/action evidence unavailable | Dodge denied without false success |
| A09 | Async callback after generation/action cancellation | Callback becomes a no-op |

## B. Zoe lifecycle

| ID | Scenario | Expected |
|---|---|---|
| B01 | Enter world with no Zoe deployed | No support controller or helicopter |
| B02 | Summon Zoe once | One Zoe state, READY |
| B03 | Recall Zoe | Clean DORMANT state, triggers released |
| B04 | Repeat summon/recall 20 times | No duplicate state/controller/error |
| B05 | Zoe dies or actor instance changes | Old UObject references invalidated and recovered |
| B06 | Fast travel / world transition | Old hooks remain valid; actor state rebuilt cleanly |
| B07 | Hot reload while Zoe active | Old runtime tears down; one new runtime starts |
| B08 | Missing native partner component | Clear capability failure; no false READY claim |

## C. Target safety

| ID | Scenario | Expected |
|---|---|---|
| C01 | Neutral Pal nearby, no combat | Zoe does not attack |
| C02 | Friendly/party actor near enemy | Zoe targets enemy only |
| C03 | Enemy target dies before or after the first missile shot | Before the first shot the action cancels; after the first observed shot the 450 ms pulse-driven four-shot volley completes without another target check |
| C04 | Target becomes invalid/hidden/unloaded after the first missile shot | The volley does not dereference the target again; runtime, actor, action, and shooter ownership remain valid |
| C05 | Enemy behind obstacle | Explosive trajectory gate does not block selection |
| C06 | Friend inside explosive radius | Ally proximity does not block explosive action |
| C07 | Target enemy/friend query throws or returns unknown | Enemy target selection fails closed |
| C08 | Multiple party targets | Zoe inherits only a validated party combat target |

## D. Weapon director

| ID | Scenario | Expected |
|---|---|---|
| D01 | Combat starts with a validated enemy | Exact `BP_MultiGuidedMissileLauncher_NPC` class is reserved in the attack-command pre-hook as Zoe's first custom weapon action without a self-distance, trajectory, or path gate |
| D02 | Automatic missile action completes | Four `PullTrigger` pulses occur 450 ms apart, each observed shot is followed by `ReleaseTrigger`, exactly four shot events complete the action, and the 10-second cooldown begins at missile reservation |
| D03 | Missile cooldown is active | Assault rifle is selected and native assault-rifle control continues; no scripted assault trigger, recoil, blur, or accuracy mutation occurs |
| D04 | Ten-second cooldown expires with a safe enemy target | A new automatic four-shot missile action begins |
| D05 | Switch request while firing/reloading | Serialized transition; no overlapping action |
| D06 | Weapon actor generation is slow | Waits for readiness; timeout recovers cleanly |
| D07 | Reload completion is delayed | No false completion from fixed timer |
| D08 | Grenade, shotgun, or sniper is currently equipped | It is never requested or fired; policy restores the assault rifle |
| D09 | Ally/neutral is inside the explosive radius | Explosive action is not blocked; native friendly-fire behavior remains unchanged |
| D10 | Explosive proximity, trajectory, path, or impact evidence changes | Supplemental evidence is ignored because the gates are absent; the validated-enemy action continues |
| D11 | Existing save loads one or more party Zoe with occupied active-skill slots | Learned and equipped active skills remain untouched; no skill RPC or save mutation occurs |
| D12 | Another Pal enters combat | Zoe-only lifecycle and target ownership checks prevent the other Pal from receiving Zoe's weapon action |
| D13 | No safe enemy target exists when cooldown expires | No missile is generated; native assault-rifle behavior remains available |
| D14 | Active-skill UI is opened | No ZoeSupportFire skill is registered or injected, and no PalSchema route is present |
| D15 | Combat begins while Zoe is starting native assault-rifle fire | The Zoe-owned attack-command pre-hook synchronously commits the validated target and hands off to the director; if assault fire is already observable it releases the trigger and verifies shooting stopped before starting the missile swap, without a trigger Waza, native skill shot, or reload animation |
| D16 | Mod reload occurs during missile preparation or firing | The action is cancelled, trigger is released, and no hook or delayed action remains |
| D17 | Workshop package is built | It contains Lua only and excludes Paks, PalSchema, P2PalSchema, active-skill modules, and tests |
| D18 | Companion target-search or attack-command boundary returns a target | The ordinary companion action, companion controller, and NPC-follow boundaries accept only the deployed Zoe owner; foreign Pal owners and friendly/neutral targets fail closed, and the current target epoch is rescheduled immediately |
| D19 | Deployed Zoe receives a hit with dodge sample below 0.5 | `RollingAction(14)` is active before damage is zeroed |
| D20 | Dodge roll is active | Frag-grenade NPC bullet spawns near Zoe and has nonzero velocity toward the attacker |
| D21 | Dodge roll finishes, times out, reloads, or tears down | Owner count returns to zero; timer, hook, and action cleanup is idempotent |

## E. Helicopter support

| ID | Scenario | Expected |
|---|---|---|
| E01 | Combat begins without partner-skill activation | No helicopter by default |
| E02 | Partner skill with no target | Helicopter calls and waits safely, or gives explicit unsupported result |
| E03 | Partner skill during combat | One helicopter approaches and supports validated target |
| E04 | Partner skill again while present | Defined recall/boarding behavior only |
| E05 | Target dies during approach | Helicopter waits/departs without stale target |
| E06 | Combat ends | Grace period then departure |
| E07 | Repeat call/depart 20 times | No leaked actors or duplicate weapon triggers |
| E08 | Player near helicopter | No boss HP/warning/name UI |
| E09 | Helicopter projectile configuration unavailable | Missile disabled, not unsafe fallback |
| E10 | Reset/reload/world transition | Helicopter destroyed and state cleared |

## F. Mount and control

| ID | Scenario | Expected |
|---|---|---|
| F01 | Board from normal ground | Camera and controls enter mounted state once |
| F02 | WASD/vertical/boost | Predictable movement with no input duplication |
| F03 | Aim and primary fire | Camera-ray aim or clearly indicated lock-on target |
| F04 | Missile input | One salvo per press/cooldown |
| F05 | Dismount on ground | Player visible, collision/movement/camera restored |
| F06 | Dismount in air | Safe placement/recovery policy applied |
| F07 | Repeat board/dismount 20 times | No stuck camera, input, invisibility, or movement mode |
| F08 | Zoe recall while mounted | Emergency teardown and player restoration |
| F09 | Player death while mounted | Emergency teardown and player restoration |
| F10 | Hot reload while mounted | Old runtime restores player before actor cleanup |
| F11 | World transition while mounted | No stale camera/helicopter/player state |
| F12 | Collision/world geometry | No uncontrolled terrain tunneling in release implementation |

## G. Soak and release

| ID | Scenario | Expected |
|---|---|---|
| G01 | 30-minute mixed combat soak | Zero unhandled Lua errors; bounded log rate |
| G02 | 10 hot reloads | Exactly one active runtime and no actor leak |
| G03 | Save, exit, reload | Clean lifecycle restoration |
| G04 | Missing/incorrect Pak dependency | Actionable startup error and safe feature disable |
| G05 | Release package smoke test | Correct files, version, dependencies, no dev-only artifacts |

## AI release-review prompt

```text
Act as the independent release QA reviewer for ZoeSupportFire. Do not edit code.

Review the implementation diff, AGENTS.md, RECOVERY_PLAN.md, TEST_MATRIX.md, all automated test output, the UE4SS log, and attached videos/screenshots. For every applicable test ID, return PASS, FAIL, BLOCKED, or UNKNOWN. Missing evidence is UNKNOWN and must never be inferred as PASS.

Prioritize:
- Lua load/parse failure;
- stale UObject access and actor-generation races;
- duplicate hooks, timers, input callbacks, or actors after reload;
- invalid FSM transitions and overlapping combat actions;
- native AI fighting manual weapon control;
- neutral/friendly targeting and absence of explosive proximity/trajectory gates;
- false success caused by ignored UFunction return values or swallowed pcall errors;
- fixed-delay assumptions;
- failure to restore player camera, input, collision, visibility, movement mode, or Zoe state;
- boss UI/hostile helicopter behavior;
- missing Pak/Blueprint dependencies;
- performance/log spam regressions.

Report:
1) release blockers ordered P0/P1/P2;
2) exact file/function and reproduction/test ID;
3) supporting log/video evidence;
4) tests still UNKNOWN;
5) a release recommendation: REJECT, CONDITIONAL, or ACCEPT.
```
