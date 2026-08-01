# ZoeSupportFire P1C0 candidate handoff

P0 is closed at commit `b162fce` and annotated tag `p0-foundation-validated`. P1A is closed at commit `8a355b77c96278083df4ef011e5d847ed6eaf7f9` and annotated tag `p1a-target-observation-validated`. P1B is closed at commit `1e54cce3b584a103a7d650805e068f928895e0cd` and annotated tag `p1b-assault-readiness-validated`. The current `p1c0-trigger-ownership-audit` branch is an unvalidated P1C0 candidate that observes native trigger ownership, exact shot evidence, and exact stop evidence without invoking any gameplay control. Its in-game status is `UNKNOWN`; it must not be committed or tagged until the required live episodes pass. Firing, aiming, reload control, native AI suppression or target/attack writes, weapon preparation mutations, spawning or destroying actors, other weapons, helicopter, mounting, input, camera, movement, visibility, collision, automatic revive, and native-data changes remain disabled.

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

P0 runtime foundation is now live-validated PASS.

## P1A read-only target observation

P1A adds four acyclic modules under `Scripts/zsf/combat/`: the legal observation-state machine, deterministic native candidate collection, strict tri-state safety evaluation, and the lifecycle-connected observer. Candidate priority is `trainer`, `active_party_pal`, then `zoe_native_action`. Only current native action evidence is read; P1A does not scan the world, use reticle/nearest-target acquisition, write native target fields, or remember a missing target.

An ALLOW verdict requires a valid and stable address, a complete party-identity scan, exact `active=true`, exact `dead=false`, exact `friend=false`, and exact `enemy=true`. Missing, failed, nil, non-boolean, conflicting, or unstable evidence is UNKNOWN. Trainer, Zoe, the active party Pal, inactive targets, dead targets, friends, and neutrals are DENY. A selected target stores only address/source plus runtime generation, Zoe actor generation, target epoch, and the selecting observer action ID; no target UObject is retained between ticks.

Runtime status explicitly reports `combat_observation_enabled=true` while `combat_control_enabled`, `weapon_control_enabled`, `automatic_revive_enabled`, `helicopter_enabled`, and `mounting_enabled` remain false. `gameplay_mutation_count` is initialized to and required to remain zero. The shared delayed observation callback validates runtime generation, actor generation, action ID, target epoch, and selected address.

`Tools/Test-P0.ps1` now allocates a unique process/GUID workspace. `Tools/Test-P0-Concurrency.ps1` proves two simultaneous validation runs use distinct workspaces and both pass. `Tools/Test-P1A.ps1` runs that concurrency regression, the full P0 regression, the P1A mock suite, Lua 5.4 parsing, protected-call ownership, global-root and forbidden-mutation scans, PowerShell AST parsing, committed target-log fixtures, and the release audit. `Tools/Test-P1A-TargetLog.ps1` returns PASS, FAIL, or UNKNOWN and never treats an unperformed combat sequence or absent native candidate as PASS.

### Failed live-log episode audit (2026-08-01 19:15 build)

The preserved failed log is `Archive/P1ALive/20260801-191536-p1a-target-observation/UE4SS.p1a-full.log` (SHA-256 `D0826FF88C28D69EDD915DC938324B2BAAD62D8A7F31EBE00D04444C16242396`). That build did not log `candidate_presence_epoch` or the selected route, so those fields are explicitly unavailable rather than inferred. All selected sources were `zoe_native_action`; `route=not_logged` below is an evidence limitation. A different stable address observed by the native routes is classified as `TRUE_TARGET_SWITCH`, while the four DEAD classifications are backed by a same-address `DENY DEAD` immediately before clear even though the old runtime logged the wrong placeholder-derived clear reason.

| target epoch | address | presence epoch | selected | cleared | seconds | clear evidence | source/route | next selection same address | seconds to later same address | classification |
|---:|---:|---|---|---|---:|---|---|---|---:|---|
| 1 | 1495502987360 | unavailable | 19:35:44.077 | 19:35:47.216 | 3.139 | DENY DEAD; runtime mislabeled `verdict_INVALID_OR_UNSTABLE_ADDRESS` | zoe_native_action/not_logged | no | - | DEAD |
| 3 | 1492133568672 | unavailable | 19:36:29.235 | 19:36:31.357 | 2.122 | DENY DEAD; runtime mislabeled `verdict_INVALID_OR_UNSTABLE_ADDRESS` | zoe_native_action/not_logged | no | - | DEAD |
| 5 | 1490690842848 | unavailable | 19:36:49.299 | 19:36:53.504 | 4.205 | DENY DEAD; runtime mislabeled `verdict_INVALID_OR_UNSTABLE_ADDRESS` | zoe_native_action/not_logged | no | - | DEAD |
| 7 | 1493486510176 | unavailable | 19:36:55.623 | 19:37:03.027 | 7.404 | different stable address selected | zoe_native_action/not_logged | no | 16.896 | TRUE_TARGET_SWITCH |
| 9 | 1492132483120 | unavailable | 19:37:03.027 | 19:37:11.486 | 8.458 | different stable address selected | zoe_native_action/not_logged | no | - | TRUE_TARGET_SWITCH |
| 11 | 1491029520400 | unavailable | 19:37:11.486 | 19:37:19.923 | 8.437 | different stable address selected | zoe_native_action/not_logged | no | 12.652 | TRUE_TARGET_SWITCH |
| 13 | 1493486510176 | unavailable | 19:37:19.923 | 19:37:20.977 | 1.054 | `zoe_not_deployed` | zoe_native_action/not_logged | no | - | ZOE_RECALL |
| 15 | 1491029520400 | unavailable | 19:37:32.575 | 19:37:35.742 | 3.167 | `zoe_not_deployed` | zoe_native_action/not_logged | yes, after redeploy | 1.056 | ZOE_RECALL |
| 17 | 1491029520400 | unavailable | 19:37:36.798 | 19:37:42.084 | 5.286 | different stable address selected | zoe_native_action/not_logged | no | 2.105 | TRUE_TARGET_SWITCH |
| 19 | 1490698539120 | unavailable | 19:37:42.084 | 19:37:44.189 | 2.105 | different stable address selected | zoe_native_action/not_logged | no | 1.056 | TRUE_TARGET_SWITCH |
| 21 | 1491029520400 | unavailable | 19:37:44.189 | 19:37:45.245 | 1.055 | different stable address selected | zoe_native_action/not_logged | no | 8.439 | TRUE_TARGET_SWITCH |
| 23 | 1490698539120 | unavailable | 19:37:45.245 | 19:37:48.448 | 3.203 | different stable address selected | zoe_native_action/not_logged | no | - | TRUE_TARGET_SWITCH |
| 25 | 1490824720400 | unavailable | 19:37:48.448 | 19:37:53.684 | 5.236 | different stable address selected | zoe_native_action/not_logged | no | - | TRUE_TARGET_SWITCH |
| 27 | 1491029520400 | unavailable | 19:37:53.684 | 19:37:54.746 | 1.063 | `zoe_not_deployed` | zoe_native_action/not_logged | no | - | ZOE_RECALL |
| 29 | 1497467351184 | unavailable | 19:38:32.770 | 19:38:58.023 | 25.253 | DENY DEAD; runtime mislabeled `verdict_INVALID_OR_UNSTABLE_ADDRESS` | zoe_native_action/not_logged | no | - | DEAD |

Audit totals are `DEAD=4`, `ZOE_RECALL=3`, `TRUE_TARGET_SWITCH=8`, and all other classifications zero. No same-address selection occurred twice without an intervening clear. The rapid same-address recurrence at epochs 15→17 followed an actual recall/redeploy and is not route-instability churn. The failed build nevertheless had two confirmed runtime defects: addressless route placeholders were admitted as candidates and could overwrite DEAD clear reasons, and it selected the first newly observed ALLOW address without first preserving an already-selected ALLOW address still present in the complete route set.

P1A.1 separates source+route observations from stable candidates. Only a valid UObject whose address is stable across two reads can enter the candidate set. Stable candidates are deduplicated after all routes are probed, carry a monotonic `candidate_presence_epoch`, and keep deterministic canonical route metadata. Addressless route results remain DEBUG change-only diagnostics and never receive safety verdicts. The selected target is evaluated first and retained while it remains currently present and ALLOW; there is no grace period or remembered target.

The corrected checker is chronological and episode-aware. It rejects consecutive unchanged route/candidate/verdict records, unknown-address candidate records, selection without an ALLOW verdict for the same presence epoch, duplicate selection without clear, mismatched clear identity, DEAD clear without DENY DEAD, and rapid same-address reselection after an instability clear. It does not reject a legitimate repeated verdict in a later presence epoch.

### Validated P1A.1 live run (2026-08-01 20:35 build)

The authenticated full log is preserved locally as `Archive/P1ALive/20260801-203253-p1a11-route-identity/UE4SS.p1a11-full.log` (SHA-256 `DD911EF299C3842E9245231CF4E299197D777C66627216920293FBE39EEA41C0`). `Tools/Test-P1A-TargetLog.ps1` reported PASS for the performed sequence and manual gameplay observation. It parsed 2,267 physical lines and 269 ZSF records over 28.85 minutes: 9 selected episodes, 9 matching clears, 4 DEAD clears, 2 recall clears, 3 native-evidence-loss clears, no unclassified episode, and zero rapid same-address reselections. Route, candidate, and verdict change-only duplicate violations were all zero; every candidate had an address and all 13 presence epochs were valid.

The first isolated hostile stayed selected for 16.700 seconds and cleared only after an exact same-address `DENY DEAD`. During the second live boundary, target epoch 8 stayed selected for 20.844 seconds and cleared as `zoe_not_deployed` when Zoe was recalled while the target was alive. A neutral Pal was observed for more than five seconds without Zoe attacking or moving toward it. Later player defeat and manual respawn were native gameplay after the required recall boundary; `automatic_revive_enabled=false` remained logged and no Lua revive occurred.

Startup reported mandatory capabilities ready, `combat_observation_enabled=true`, and every gameplay-control flag false. The log contained no bootstrap/load error, stack trace, nil-call error, unhandled error, or prohibited gameplay API name. All 17 deployed runtime Lua files still matched source SHA-256 after exit. All 35 pre-deployment Pak, PalSchema, Info.json, and Workshop records matched byte-for-byte after the run.

P1A is live-validated and closed.

## P1B exact assault-rifle preparation candidate

P1B is deliberately narrower than combat control. It may inspect the native generator and shooter components, adopt an already-ready exact assault rifle without mutation, or make at most one `GenerateWeapn(3, true)`, one `ChangeWeapon(exact_weapon, true)`, and one `EquipWeapon()` request per weapon action. Those three requests are the only approved P1B gameplay mutations. Dispatch is logged separately from verified completion and is never reported as readiness.

The installed UE4SS object dump provides the exact native contract used by this candidate:

- line 49,367: `/Script/Pal.PalWeaponBase:WeaponType`
- lines 51,772-51,780: `/Script/Pal.PalNPCWeaponGenerator:WeaponActorBP`, `GenerateWeapn(EPalWeaponType, bool)`, and `EquipWeapon()`
- lines 58,049-58,076: `/Script/Pal.PalShooterComponent:GetHasWeapon()` returning `PalWeaponBase` and `ChangeWeapon(PalWeaponBase, bool)`
- line 99,894: `EPalWeaponType::AssaultRifle [v: 3]`

`weapon_identity.lua` fails closed unless it can verify a valid object, a stable address, full object/class names, and that exact enum identity. Fuzzy names and a requested Lua type are not identity evidence. `weapon_state.lua` owns the legal state sequence: `DORMANT`, `WAITING_FOR_COMPONENTS`, `WAITING_FOR_QUIET_WINDOW`, `INSPECTING_EXISTING`, `REQUESTING_GENERATION`, `WAITING_FOR_WEAPON_ACTOR`, `REQUESTING_EQUIP`, `VERIFYING_READY`, `READY`, and `FAILED`. `weapon_preparation.lua` owns component discovery, the three bounded requests, two-sample readiness, action cancellation, and structured evidence.

The only preparation paths are `ADOPTED_EXISTING`, `EQUIPPED_EXISTING`, and `GENERATED_AND_EQUIPPED`. READY requires two consecutive complete samples with the same runtime generation, Zoe actor generation, weapon action ID, exact weapon address and identity, matching generator and shooter references, and deployed state. Any selected P1A target blocks mutations. Candidate appearance, loss, or target-route changes do not trigger generation or re-equipping after readiness.

P1B reuses the centrally registered observer action rather than adding an untracked timer. Every callback validates runtime generation, actor generation, observer action ID, weapon action ID, expected generator address, and expected weapon address when applicable. Recall, actor replacement, world loss, fast-travel teardown, and runtime teardown cancel the action, clear retained references, and return the state machine to `DORMANT`; the Lua layer never destroys a weapon actor. Generation and equipment are polled from observable component references with a bounded watchdog. No fixed delay is treated as success and a failed deployment is not retried automatically.

Runtime status for this candidate is `runtime_mode=P1B_WEAPON_PREPARATION_ONLY`, `gameplay_enabled=true`, and `gameplay_scope=WEAPON_PREPARATION_ONLY`. Combat observation, weapon preparation, generation, and equip capabilities are enabled. Combat control, firing, aiming, reload control, movement control, automatic revive, helicopter, and mounting remain false. Approved and unexpected gameplay mutations are reported separately; `unexpected_gameplay_mutation_count` must remain zero.

Dependency-free validation passes 27 P1B mock cases in addition to the P0 and P1A regressions. Mock evidence remains distinct from the live result below.

### Validated P1B live run (2026-08-01)

Only `Scripts/main.lua` and the 19 runtime modules under `Scripts/zsf/` were deployed after backing up the active 18-file Scripts tree at `Archive/P1BLive/20260801-220528-p1b-assault-readiness/pre-deploy-active-mod/Scripts/`. Source and active SHA-256 values matched for all 20 deployed Lua files. `Scripts/tests` was absent from the active mod. Pak, PalSchema, Info state, and Workshop protection covered 33 records with zero pre/post mismatches.

The run started from a fully stopped game and a recalled Zoe. After a five-second recalled boundary, Zoe was summoned and observed quietly for ten seconds, recalled for five seconds, resummoned and observed for nine seconds, then fast-travelled while READY. The post-travel recalled boundary was observed for another five seconds, followed by a normal save, return to title, and game exit. No player combat was used as the primary test.

The complete log is `Archive/P1BLive/20260801-220528-p1b-assault-readiness/UE4SS.p1b-full.log`, 167,631 bytes, SHA-256 `9ADB57A7E1F30695EFDD2F61D9DE8667E509541503884F780C39A1965BE2449A`. It contains 2,075 physical lines and 77 ZSF records. `Tools/Test-P1B-WeaponLog.ps1` returned PASS for the performed sequence and manual observation.

Live discovery verified the native component routes and exact metadata. The generator was `BP_NPCWeaponGenerator_GrassBoss_C` at address `2172629251328`; the shooter was `/Script/Pal.PalShooterComponent` at address `2178055474624`. Both independent weapon references reported the same `BP_AssaultRifle_NPC_GrassBoss_C` at address `2175061059632` with exact `EPalWeaponType::AssaultRifle(3)` identity and complete full object/class names.

Weapon actions 1 and 2 each produced consecutive readiness samples `1,2` and one READY event through `ADOPTED_EXISTING`. The weapon address stayed identical across recall/resummon. Generation, change, and equip requests were all zero, so no dispatch-only request was mistaken for completion. There was one manual-recall cancellation and one fast-travel cancellation, each with pending action count zero and unexpected mutation count zero. Palworld recalled Zoe before the travel world became unavailable, so the second cancellation correctly carried `reason=zoe_not_deployed`; the later `WAITING_FOR_WORLD` event supplies the correlated travel boundary.

Manual safety observation passed: Zoe displayed one assault rifle and did not fire, force aim, reload, move toward ambient neutral Pals, create a second visible weapon, revive, spawn a helicopter, change the camera, hide the player or Zoe, or mutate player movement/collision. After exit, all 20 deployed Lua hashes and all 33 protected source/active/Workshop records still matched. P1B is live-validated and closed. The `EQUIPPED_EXISTING` and `GENERATED_AND_EQUIPPED` mutation paths remain dependency-free Mock evidence because this native Zoe already supplied an exact equipped assault rifle; no unnecessary mutation was forced merely to exercise those paths.

## P1C0 native trigger-ownership audit candidate

P1C0 changes the default runtime contract to `runtime_mode=P1C0_TRIGGER_OWNERSHIP_AUDIT`, `gameplay_scope=OBSERVATION_ONLY`, and `gameplay_enabled=false`. Combat observation and the trigger audit are enabled, but combat control, weapon generation/equip/fire, aim, reload, movement, and native-AI suppression are false. Weapon preparation runs under `ADOPT_EXISTING_ONLY`; it can verify and retain the already-equipped exact assault rifle proven by P1B, but defensive guards reject every generation or equipment mutation path.

The installed UE4SS object dump supplies five exact reflected audit candidates: `/Script/Pal.PalShooterComponent:PullTrigger`, `ReleaseTrigger`, `SetShootingHold`, `OnShootBullet`, and `/Script/Pal.PalMonsterEquipWeaponBase:ShootOneBullet`. All registrations use the central hook registry and the same idempotent teardown. Hook callbacks are protected by the registry's captured runtime generation, then filtered to the exact P1B shooter/weapon addresses. Unrelated NPC and player receivers are ignored. The Lua code never invokes those trigger methods.

`fire_audit_state.lua` owns the legal observation states and terminal boundaries. `shot_evidence.lua` admits only `PalMonsterEquipWeaponBase.ShootOneBullet` or `PalShooterComponent.OnShootBullet` as countable routes and reads four reflected shooter booleans strictly. `trigger_audit.lua` requires a P1A selected target, a matching native trigger entry, and a countable shot before creating an episode. It declares exact stop only after two consecutive samples where `bIsShooting`, `bIsRequestPullTrigger`, `bIsHoldTrigger`, and `bIsShootingHold` are all strict `false`. A death stop must match the episode target address and target epoch; recall uses a cached verified shooter only long enough to read the stop state after lifecycle cleanup.

Missing hook paths, a shot without a matching trigger, a trigger without countable shot evidence, a shot after stop verification begins, an unready exact adopted rifle, or any nonzero mutation ledger produces an explicit boundary rather than a control fallback. World transition clears an incomplete episode without fabricating completion. The required live closure needs two separate completed episodes: `TARGET_DEAD` while Zoe remains deployed and `ZOE_RECALLED` while the second target is still alive. Both must identify an approved exact shot route, at least one matching native trigger entry, at least one observed shot, and two false stop samples, with zero post-stop shots.

Dependency-free coverage currently passes 20 P1C0 cases, including quiet baseline, unrelated NPC/player receivers, paired and conflicting evidence, both required stop reasons, stale runtime/actor/weapon/target/episode tokens, prior-death isolation for a second live target, stable terminal boundaries, and hot reload with one effective hook per path. These are Mock results only. No P1C0 live log has been accepted yet, so the current candidate remains `UNKNOWN` and has no closure commit or tag.

## Local validation

Run `Tools/Test-P0.ps1` with Lua 5.4 `luac` and `lua` paths. Pass `-LuaCompiler` and `-LuaInterpreter`, or set `ZSF_LUA54_LUAC` and `ZSF_LUA54_LUA`. Missing tools and non-5.4 versions are actionable failures, never skipped. The harness parses every Lua file, inspects bytecode for implicit global writes, enforces protected-call ownership and the P0 gameplay API denylist, verifies the archive, compares Paks/PalSchema with the archive, and runs dependency-free mock UE4SS tests.

`Tools/Test-P1C0.ps1` is the current aggregate validator. It invokes P0, P1A, and P1B in P1C0 compatibility mode, runs the 20 P1C0 mocks and trigger-log PASS/FAIL/UNKNOWN fixtures, parses every Lua and PowerShell file, enforces the single runtime root and protected-call owner, rejects P1C0 gameplay method invocations or target writes, and invokes the release audit. `Tools/Test-Release.ps1` invokes the P0 regression harness and additionally checks version/package metadata, the release file layout, development-only artifacts, approved Pak hash and entries, exact PalSchema files/hashes, and native data semantics. Its default source projection treats `Scripts/tests` as source-only. Before publication, pass the actual staging directory with `-ReleaseRoot`; strict staging mode rejects tests, Tools, Archive, Git metadata, build output, logs, and other development-only artifacts. Use `-CheckDeployedCopies` only after intentionally deploying the same candidate.

Run `Tools/Test-P0-ColdStartLog.ps1 -LogPath <UE4SS.log> -SequenceStatus PERFORMED -ManualGameplayObservation PASS -InitialExpectedState RECALLED` only after the documented recalled-save summon/recall sequence and a separate manual gameplay-safety observation. Use `DEPLOYED` only for a test whose observed initial save state is deployed. Without the sequence and manual evidence inputs, the checker returns `UNKNOWN` rather than inferring gameplay safety from absent API strings.

Run `Tools/Test-P1B-WeaponLog.ps1 -LogPath <UE4SS.log> -SequenceStatus PERFORMED -ManualGameplayObservation PASS` only after the documented recalled-save, quiet summon, neutral observation, recall/resummon, and fast-travel sequence. Without both explicit evidence inputs the checker returns `UNKNOWN` rather than treating absent forbidden strings as safety proof.

Run `Tools/Test-P1C0-TriggerLog.ps1 -LogPath <UE4SS.log> -SequenceStatus PERFORMED -ManualGameplayObservation PASS` only after one cold run containing a quiet neutral interval, a native fire episode ending in target death, a second native fire episode ending when Zoe is recalled while the target remains alive, resummon, fast travel, and normal exit. The checker reports the exact native trigger entry points, countable shot routes, episode/stop totals, post-stop violations, unrelated ignored receivers, ownership result, mutation count, and a final PASS/FAIL/UNKNOWN. Absent live episodes remain UNKNOWN.

Mock results are not in-game evidence. The P0.3 cold-start provides the required P0 lifecycle evidence in addition to the load, logger, capability, controller-dispatch, and manual safety evidence. P0 is complete. The authenticated P1A.1 combat run and corrected chronological checker close P1A. The authenticated P1B readiness run, exact identity/reference evidence, lifecycle cancellation evidence, and manual safety observation close P1B. P1C0 is implemented only as an observation candidate and remains open until its UE4SS cold-run log is reviewed; P1C1 and P1C2 are intentionally unstarted.
