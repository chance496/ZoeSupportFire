# ZoeSupportFire P0 handoff

This tree implements P0 only: a loadable, observable UE4SS Lua foundation. All combat, spawning, helicopter, mounting, input, camera, movement, visibility, collision, and native-data work is intentionally disabled.

## Rollback point

- Prototype snapshot: `Archive/0.2.6-prototype/`
- Snapshot manifest: `Archive/0.2.6-prototype/MANIFEST.sha256`
- Prototype `Scripts/main.lua` SHA-256: `384008D513951F192B5EDD671C2950B911986992B806FDC751FE5A3C90AA6715`
- Local baseline tag: `prototype-0.2.6`
- No remote is configured by this task.

The archive is excluded from Git so that it remains a local rollback payload. The manifest is the byte-for-byte restoration authority.

## Runtime contract

- The only project runtime root is `_G.ZoeSupportFireRuntimeV1`.
- `Scripts/main.lua` is bootstrap-only.
- `zsf.result` is the only module allowed to invoke protected calls directly.
- Registrations and delayed actions are centrally visible and share one idempotent teardown.
- Every delayed callback carries and validates runtime generation, actor generation, and action id.
- Zoe observation is read-only and stores addresses/slot metadata, not gameplay ownership.
- Diagnostic commands are installed only if both registration and unregistration APIs exist.
- Canonical commands are `zsf.status`, `zsf.reset`, and `zsf.dumpcaps`; underscore aliases are `zsf_status`, `zsf_reset`, and `zsf_dumpcaps`.
- UE4SS command parsing preserves dots because it splits the command name only at spaces. Official UE4SS `main` source at commit `662df91503379fc383bc745f7ade795d7b2ca215` exposes registration but no console-command unregistration function, so that build correctly gets no ZSF diagnostic registrations.

## P0 runtime-closure investigation

The first real UE4SS cold-start disproved the package-path hypothesis: `require("zsf.bootstrap")` loaded, mandatory capabilities passed, and the delayed observer continued polling. The observer stopped at `GetController` with `dispatch_failed`.

The confirmed cause was the generic dispatcher in `Scripts/zsf/ue.lua`, not evidence that the reflected UFunction was absent. The pre-closure dispatcher read `object[method_name]` and rejected every member whose Lua type was not exactly `function`. UE4SS may expose a reflected UFunction as callable userdata, while the archived prototype's direct `actor:GetController()` syntax invoked that proxy without this Lua-type gate. The closure patch now treats only a nil member as unavailable and invokes every present member dynamically inside `zsf.result`; a non-callable value still becomes a structured `dispatch_failed` result. `GetController` then performs a separate returned-UObject validity check, so nil or invalid controllers become `verification_failed`, never functional success.

The observer emits one `zoe_controller_probe` per runtime with trainer/member/controller metadata and emits one `zoe_controller_discovery` only after a verified controller is selected. The only currently implemented discovery route is `route=ufunction`; property and global-controller fallbacks remain unimplemented unless live evidence proves the corrected reflected call still fails.

The first cold-start also confirmed that UE4SS `print` did not supply a physical line terminator for these records. The structured logger now supplies exactly one explicit LF, escapes embedded CR/LF field data, defaults to INFO, and suppresses per-second `action_scheduled` DEBUG polling records.

## Second cold-start result (2026-08-01)

The runtime-closure build was deployed to the active UE4SS mod and exercised in the same save with Zoe recalled for at least three seconds, summoned and recalled twice with at least three seconds between transitions, followed by a normal return to title and game exit. The archived full log is `Archive/P0ColdStart/20260801-172217-runtime-closure/UE4SS.cold-start-full.log` with SHA-256 `DDB3873859A6E3CDF056C3ADDCA5299C5E4FE1050154F47B60D4A6D282D0A5F2`.

Live UE4SS evidence confirms the dispatcher fix: `GetController` was exposed as Lua `userdata`, reported UE type `UFunction`, was valid and callable, and returned a separately verified `BP_PalPlayerController_C`. The observer emitted exactly one `zoe_controller_probe` and one `zoe_controller_discovery|route=ufunction`. Structured records were physically separated, startup capabilities passed, the unavailable command API was reported safely, no per-second `action_scheduled` records appeared, and no protected-call failure was logged.

P0 is not closed. `TryGetIndividualActor()` returned the same valid actor address (`2339730296256`) while Zoe was visibly recalled, summoned, recalled, summoned, and recalled. Consequently the observer emitted one transition to `PARTY_ZOE_DEPLOYED`, no transition to `PARTY_ZOE_RECALLED`, and no additional actor-generation change for either visible cycle. On normal world exit the object finally became invalid and the observer moved to `WAITING_FOR_WORLD`; that shutdown transition is not recall evidence. `Tools/Test-P0-ColdStartLog.ps1` therefore correctly returned FAIL for missing recalled lifecycle evidence.

This was the next isolated P0 runtime boundary. No controller fallback was added because the corrected UFunction route was already live-proven. The subsequent P0.2 test selected the archived prototype's proven read-only `GetActiveActorFlag()` signal and tested that one route without any additional fallback.

## P0.2 deployment-state closure (2026-08-01)

The observer now separates party identity, actor identity, actor generation, and deployment evidence. `TryGetIndividualActor()` supplies the actor identity only. A transition to deployed or recalled requires a strictly validated boolean from `GetActiveActorFlag()` through the corrected generic dispatcher. Missing, failed, nil, or non-boolean results remain `WAITING_FOR_DEPLOYMENT_EVIDENCE` and continue polling without fabricating a state. Summon and recall transitions do not increment actor generation while the actor address is unchanged.

The active build was exercised in the same save using initial recall, summon, recall, summon, recall, with at least three seconds between inputs and a normal save and exit. The complete log is `Archive/P0ColdStart/20260801-175427-p0-2-active-flag/UE4SS.cold-start-full.log`, SHA-256 `B23D42413F5798850AA5B93AACD8EAA0659F646A3D18607B3909CBD097A99B45`.

Live evidence correlated with every visible transition while actor address `1688440202880` and `actor_generation=1` remained stable:

```text
active_flag=false -> PARTY_ZOE_RECALLED
active_flag=true  -> PARTY_ZOE_DEPLOYED
active_flag=false -> PARTY_ZOE_RECALLED
active_flag=true  -> PARTY_ZOE_DEPLOYED
active_flag=false -> PARTY_ZOE_RECALLED
```

World loading briefly produced an earlier `active_flag=true` sample before the initial stable recalled sample. The original checker found the required later subsequence but did not reject that leading false-positive state. Final counts were `active_flag_true=3`, `active_flag_false=3`, `deployed=3`, `recalled=3`, with no observation failure or P0 gameplay behavior. Post-game hashes matched all 13 deployed runtime Lua files and all 33 protected source/active/Workshop records.

P0.2 proved the active-flag route and normal summon/recall transitions, but P0 remained conditional until the initial public lifecycle state was stabilized.

## P0.3 initial lifecycle baseline closure (2026-08-01)

The observer now keeps the first deployment state private until two consecutive strict booleans agree for the same party handle, actor address, actor generation, and route. A transient `true, false, false` sequence therefore commits only `PARTY_ZOE_RECALLED`. UNKNOWN evidence, world/controller loss, handle changes, actor loss/replacement, and actor-generation changes reset the uncommitted candidate. After the baseline commits, normal validated flag changes remain immediate and do not use the initial debounce.

Mock coverage increased to 29 tests, including recalled and deployed initial baselines, `true -> false -> false`, alternating evidence, nil/non-boolean resets, invalid-controller reset, actor replacement, immediate post-baseline transitions, stable generation, and the rate-limited unstable-baseline warning. The cold-start checker now accepts `-InitialExpectedState RECALLED` or `DEPLOYED`, requires exactly one matching baseline commit, rejects every public lifecycle state before that commit, verifies the first public state, and requires the exact five-state lifecycle sequence when an initial state is supplied.

The active Scripts tree was backed up at `Archive/ActiveModBackups/20260801-182124-pre-p0-3-initial-baseline/`. Only `Scripts/main.lua` and the 12 `Scripts/zsf/*.lua` modules were deployed; source/active hashes matched for all 13 files and `Scripts/tests` was absent from the active mod.

The same recalled save was then exercised after a clean authenticated Steam start: initial recall for at least four seconds, summon, recall, summon, recall, with at least four seconds after every input, followed by a normal save, return to title, and game exit. The full log is `Archive/P0ColdStart/20260801-182153-p0-3-initial-baseline/UE4SS.cold-start-full.log`, 148,524 bytes, SHA-256 `890E42F1AF233C2CFE0688A8B4BF14C2A0E00B4EB2E965A519BDE14315F8AB48`, and matches the active `UE4SS.log` byte-for-byte.

The live world-loading samples were `true, false, false`. The first `true` produced only `zoe_initial_deployment_candidate`; the second consecutive `false` emitted one `zoe_initial_deployment_baseline_committed|state=PARTY_ZOE_RECALLED` before the first public party lifecycle state. The exact public sequence was:

```text
PARTY_ZOE_RECALLED
PARTY_ZOE_DEPLOYED
PARTY_ZOE_RECALLED
PARTY_ZOE_DEPLOYED
PARTY_ZOE_RECALLED
```

Actor address `1837044429760` and `actor_generation=1` remained stable throughout. The checker reported `matched=5 required=5`, `initial_expected=RECALLED`, `initial_committed=RECALLED`, `unexpected_prefix_states=0`, no observation/evidence failures, no INFO polling spam, and `P0_COLDSTART PASS` with exit 0. Manual gameplay safety was PASS: no forced combat, weapon creation, revive, helicopter, camera, visibility, movement, or collision mutation occurred. All 13 deployed Lua hashes and all 34 protected source/active/Workshop records still matched after exit.

P0 runtime foundation is now live-validated PASS. P1 remains intentionally unstarted until the next reviewed instruction.

## Local validation

Run `Tools/Test-P0.ps1` with Lua 5.4 `luac` and `lua` paths. Pass `-LuaCompiler` and `-LuaInterpreter`, or set `ZSF_LUA54_LUAC` and `ZSF_LUA54_LUA`. Missing tools and non-5.4 versions are actionable failures, never skipped. The harness parses every Lua file, inspects bytecode for implicit global writes, enforces protected-call ownership and the P0 gameplay API denylist, verifies the archive, compares Paks/PalSchema with the archive, and runs dependency-free mock UE4SS tests.

`Tools/Test-Release.ps1` invokes the P0 harness and additionally checks version/package metadata, the release file layout, development-only artifacts, approved Pak hash and entries, exact PalSchema files/hashes, and native data semantics. Its default source projection treats `Scripts/tests` as source-only. Before publication, pass the actual staging directory with `-ReleaseRoot`; strict staging mode rejects tests, Tools, Archive, Git metadata, build output, logs, and other development-only artifacts. Use `-CheckDeployedCopies` only after intentionally deploying the same P0 candidate.

Run `Tools/Test-P0-ColdStartLog.ps1 -LogPath <UE4SS.log> -SequenceStatus PERFORMED -ManualGameplayObservation PASS -InitialExpectedState RECALLED` only after the documented recalled-save summon/recall sequence and a separate manual gameplay-safety observation. Use `DEPLOYED` only for a test whose observed initial save state is deployed. Without the sequence and manual evidence inputs, the checker returns `UNKNOWN` rather than inferring gameplay safety from absent API strings.

Mock results are not in-game evidence. The P0.3 cold-start provides the required live lifecycle evidence in addition to the load, logger, capability, controller-dispatch, and manual safety evidence. Initial-baseline accuracy, the exact active-flag/state sequence, and the strengthened cold-start checker all pass, so P0 runtime closure is complete; P1 remains intentionally unstarted pending review.
