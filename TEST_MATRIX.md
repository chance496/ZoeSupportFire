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
| A08 | Unit-test safety when enemy/friend/trace status is unavailable | Explosive action denied |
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
| C03 | Enemy target dies mid-action | Fire stops and action cancels |
| C04 | Target becomes invalid/hidden/unloaded | No stale UObject use |
| C05 | Enemy behind obstacle | No unsafe explosive shot |
| C06 | Friend inside explosive radius | Explosive denied |
| C07 | Enemy/friend query throws or returns unknown | Safety fails closed |
| C08 | Multiple party targets | Zoe inherits only a validated party combat target |

## D. Weapon director

| ID | Scenario | Expected |
|---|---|---|
| D01 | Stable medium range | Assault rifle selected and remains stable |
| D02 | Stable close range | Shotgun selected after dwell threshold |
| D03 | Stable long range | Sniper selected after dwell threshold |
| D04 | Hover around each threshold | No repeated switch thrashing |
| D05 | Switch request while firing/reloading | Serialized transition; no overlapping action |
| D06 | Weapon actor generation is slow | Waits for readiness; timeout recovers cleanly |
| D07 | Reload completion is delayed | No false completion from fixed timer |
| D08 | Grenade multi-target safe case | One grenade action, then firearm recovery |
| D09 | Rocket safe case | One rocket action, then firearm recovery |
| D10 | Explosive target becomes unsafe before trigger | Action cancels without firing |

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
- neutral/friendly targeting and explosive safety;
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
