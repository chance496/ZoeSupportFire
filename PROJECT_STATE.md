# ZoeSupportFire project state

## Canonical source

- Active consolidation branch: `p2-consolidated-0.2.22`
- P2 runtime baseline: published `0.2.21` assault-rifle and multi-guided
  missile AI collected from the `codex/p2-missile-launcher` worktree.
- Current release candidate: `0.2.22`, adding the pre-damage 50% rolling
  dodge and direct frag-grenade counter projectile.
- `Scripts/`, `Info.json`, `README_KO.txt`, `Workshop/`, and
  `Tools/Build-P2WorkshopRelease.ps1` are the authoritative P2 source and
  packaging inputs.

## Preserved history

- `p2-dodge-grenade-counter` at `e78e2c2` preserves the first dodge
  implementation made from the obsolete `0a7f420` source. It is reference
  material only and must not be released.
- `Archive/Releases/P2History/` contains the former `dist/` outputs from
  0.2.6 through 0.2.21. They are retained for recovery and comparison.
- The P3 and P3R worktrees remain separate. No partner-skill, helicopter,
  Pak, PalSchema, or mounting content belongs in a P2 package.

## Release layout

- `dist/` is reserved for the current release candidate only.
- Build with `Tools/Build-P2WorkshopRelease.ps1`.
- A valid P2 package contains Lua scripts, metadata, README, thumbnail, and
  workshop metadata only. Tests, tools, archives, P3 assets, and native Pak
  content are excluded.
