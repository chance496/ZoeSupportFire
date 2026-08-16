# Zoe helicopter controller

`BP_ZSFHelicopterFlightController` is the cooked native `Character` controller used
by the helicopter partner skill. Its native `CharacterMovementComponent`
provides collision-aware flying, native frame-rate input, and gradual
movement-oriented turning. Lua owns only the summon and mount session lifecycle.

Editor source asset:

`/Game/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterFlightController`

Build the combined native partner-skill/controller PAK with:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Tools\Build-HelicopterNativePak.ps1 -Force
```
