# ZoeSupportFire repository guidance

## Goal

Build a release-quality Palworld UE4SS Lua + native Pak mod in small, testable milestones. Zoe must use multiple weapons safely, and her partner skill must call a controllable helicopter.

## Non-negotiable engineering rules

- Read `RECOVERY_PLAN.md` and `TEST_MATRIX.md` before changing code.
- Work on one milestone only. Never combine P0-P5 into one task.
- `main.lua` is bootstrapping only and must remain below 150 lines.
- All Lua files must pass a Lua 5.4-compatible syntax check.
- No implicit project globals. Use one versioned runtime root only.
- Every hook and delayed action must be registered centrally and cleaned by idempotent teardown.
- Every async callback validates runtime generation, actor generation, and action id.
- Do not use raw `pcall` outside the shared safe-call/result wrapper.
- Do not swallow an error or report success based only on `pcall` returning true.
- Do not use a fixed delay as proof of completion. Poll an observable condition or use an event, with timeout and recovery.
- Only one subsystem may own movement, weapon switching, or firing at a time.
- Enemy target selection fails closed. Explosive actions add no ally/neutral,
  self-distance, trajectory, projectile-path, or impact-region gates.
- No raw helicopter/combat mode strings outside their state-machine modules.
- Missing evidence is `UNKNOWN`, not `PASS`.
- Do not modify generated UE4SS type/binding files.

## Validation before completion

1. Run Lua syntax checks for every Lua file.
2. Run dependency-free pure-logic and mock-UE4SS tests.
3. Run teardown/reload tests.
4. Review the uncommitted diff with a separate review pass.
5. Report exact commands, outputs, untested runtime assumptions, and required in-game evidence.

## Code review rules

Prioritize P0/P1 findings involving load failure, crashes, stale UObjects, duplicate hooks/timers, invalid state transitions, player control/camera not restored, neutral/friendly targeting, actor leaks, fixed-delay races, and false success logs. Ignore cosmetic style unless it hides one of those defects.
