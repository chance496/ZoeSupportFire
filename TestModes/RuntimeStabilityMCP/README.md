# Runtime stability test MCP candidate

This workspace-only candidate extends the existing Palworld runtime MCP input
helper and read-only adapter. It is development tooling and is excluded from
Workshop packaging. No external server or active game adapter was modified by
the authoring subagent; the parent owns installation and live verification.

`original-hashes.json` records the source location and SHA256 for every copied
upstream source/dependency. `original/` preserves originals, `candidate/` holds
the narrowly changed helper, TypeScript and Lua. Compiled JavaScript is produced
by `Test-Protocol.mjs`; no upstream files are overwritten.

## Input

The helper adds Q, C, LEFTSHIFT and LEFTCONTROL, 1–3 simultaneous keys, and
LEFT/RIGHT mouse holds (including simultaneous aim and fire). All holds are
20–2000 ms. Exact executable ownership and foreground are rechecked before
every down event and at most 25 ms between held-input checks. Every attempted
key/button is released in reverse order in `finally`, including native failure
or focus loss. Calls must be sequential; no arbitrary windows or UFunctions are
accepted. A synchronous optional PNG capture adds its processing time to hold.

Example arguments to `candidate/scripts/palworld-window-control.ps1` (use the
fixed installed Palworld executable with `-ExpectedExecutable`):

```powershell
-Operation press_key -Key LEFTCONTROL -HoldMs 500
-Operation press_keys -KeysCsv 'LEFTSHIFT,W' -HoldMs 1000
-Operation hold_mouse -MouseButtonsCsv 'RIGHT' -HoldMs 500 -OutputPath 'E:/absolute/workspace/held.png'
-Operation hold_input -KeysCsv 'F' -MouseButtonsCsv 'LEFT' -HoldMs 1200 -OutputPath 'E:/absolute/workspace/dismount-while-firing.png'
-Operation jump_glide -MoveForward -OutputPath 'E:/absolute/workspace/jump-glide.png'
-Operation look_mouse -DeltaX 0 -DeltaY 75
```

`OutputPath`, when supplied for one of the input operations, captures only the
verified Palworld client immediately before release. It is not an MCP schema
parameter: the development helper is called directly for this extra evidence.
The development-only `hold_input` operation combines the same key and mouse
allowlists in one bounded hold, including shooting while requesting dismount.
Current helicopter controls use LMB/WeaponUse for firing and RMB for aiming;
an RMB-only hold must not be reported as a firing test.
`jump_glide` is a fixed development-only sequence: SPACE down/up for 80 ms,
350 ms gap, second SPACE down/up for 80 ms, then 250 ms observation. Optional
`MoveForward` holds only W during that sequence. Focus/exact executable checks
run at every input boundary and during gaps, with a 2-second input deadline and
unconditional release. PNG capture occurs after observation and after all keys
are released, so image encoding cannot extend an input hold. No general command
sequence or unbounded loop is accepted.
`look_mouse` sends one relative mouse movement through Win32 SendInput, restricted
to nonzero integer deltas within ±400 on each axis. The same exact process and
foreground guards run before and after dispatch; it cannot target another window.
It does not hold keys/buttons, warp the cursor, or alter save/game data directly.
Tests compile and validate the actual INPUT ABI while exercising parameter
rejections without sending real mouse input.
The TypeScript candidate adds `press_game_keys` (`keys`, `key_hold_ms`) and
`hold_game_mouse` (`mouse_buttons`, `mouse_hold_ms`, normalized coordinates).

## Mounted lookup and glider snapshot

The normal trainer `GetController` route is preserved. For an unpossessed human
pawn, the fallback obtains GameplayStatics local controller index 0 and accepts
it only if locality is proven, controller/player `GetWorld` identities match,
and `GetRiderCharacter` matches that exact human pawn. Unknown/remote/wrong-world
and unrelated-rider states return an explicit error. Nothing is cached between
requests. `GetRiderCharacter`, `IsLocalController`/PlayerInput locality and the
world checks are based on current `Scripts/zsf/helicopter/service.lua` ownership
contracts. This fallback still requires live confirmation in the current game.

The `inspect_glider` request takes a single read-only snapshot of five owned
party slots plus the existing trainer `BP_GliderComponent` fields:
`CurrentGlider`, `CurrentGliderClass`, `CurrentGliderIndividualParameter`,
`CurrentGliderPalID` and `bIsGliding`. These are the settled read paths already
used by `Scripts/zsf/glider_probe.lua`. It does not need a spawned Zoe. It never
calls the native glider selector or `HasGliderPal`, which can install delegates.

Installation only requires replacing the three changed adapter files
`pri/locator.lua`, `pri/inspector.lua`, `pri/runtime.lua` between game sessions.
For the existing MCP tool, `inspect_character`/`get_world_state` gain mounted
lookup without a server schema change. Before the MCP server is restarted with
the new schema, `node Read-RuntimeSnapshot.mjs inspect_glider` uses the exact
existing mailbox and the compiled candidate service; this has a read-only
four-operation allowlist. Run requests sequentially with the regular MCP.

`inspect_owned_roster` extends read-only inspection to the local player's Palbox.
Use `node Read-RuntimeSnapshot.mjs inspect_owned_roster 0 64`, then use the returned
`owned.next_offset` while `owned.has_more` is true. Each request resolves ownership
again and reads at most 64 slots. It requires a confirmed local controller,
`controller.PlayerState:IsA(PalPlayerState)`, and exact reverse controller ownership
before `GetPalStorage`. The storage `TargetContainer:Num()` scalar gives the actual
slot count; `GetSlotBySlotIndex` and `IsEmpty` avoid decoding the full slot TArray
and avoid handle queries for empty slots. Counts outside 0–4096 are an explicit
error, never an empty roster result. Page/slot capacity properties are observations.

Reflection signatures are in the currently installed
`E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/UE4SS_ObjectDump.txt`:
controller PlayerState at line 6403; container Num at 42768–42769; storage
TargetContainer/PageNum/SlotNumInPage at 54708–54710; storage GetSlotBySlotIndex at
54730–54732; and PalPlayerState GetPalStorage at 55670. Parent's native audit
independently verified these current signatures. No generation/mutation API is
included; in particular current `SpawnMonsterForPlayer` was identified as a stub.

No direct party/loadout mutation API was added. Existing production evidence
identifies request callsites but does not establish the full struct/RPC ABI.
Use the actual Palbox/preset UI to preserve normal ownership and loadout paths.

## Verification

```powershell
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File Test-InputSafety.ps1
node Test-Protocol.mjs
# from candidate/ using the repository Lua 5.4 host:
lua.exe tests/runtime-adapter-smoke.lua
```

Safety tests exercise normal key/mouse combos, interruption and native failure
release, rejected inputs, wrong executable ownership, and capture-before-release.
Protocol tests perform strict TypeScript checking against the actual upstream
dependencies, transpile the candidate, and require invalid requests to make no
window-controller call. Lua tests preserve the old adapter smoke checks and add
mounted identity/locality/world rejection, non-mutating glider snapshots, owned
roster type/ownership validation, pagination and bounded empty-slot handling.
These tests send no real game input; live gameplay is assessed separately.
