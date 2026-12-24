# Zoe Multi-Guided Missile Launcher assets

Assets are stored under:

`/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/`

## Current runtime entry

PalSchema item `ZoeMultiGuidedMissileLauncher_NPC` currently resolves to:

`/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC`

The current asset chain is:

`BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC`
-> `BP_ZoeMultiGuidedMissileLauncher_NPC`
-> stock `BP_MultiGuidedMissileLauncher_NPC`
-> stock `BP_MultiGuidedMissileLauncher`

After the real launcher is equipped, Lua requests one stock parent
`OnPullTrigger` pulse at a time. A pulse is counted only when the matching
`PalShooterComponent.OnShootBullet` boundary is observed. Confirmed shots are
spaced by 0.5 seconds; a missing confirmation is retried after 0.45 seconds,
with three retries per shot and a five-second whole-salvo deadline. The active
launcher exposes `bSalvoActive_Zoe`, `SalvoRemaining_Zoe`,
`SalvoShotsFired_Zoe`, `bSalvoAwaitingShot_Zoe`, and `bSalvoFailed_Zoe` as the
read-back state. The rifle is restored only after four actual shots or an
explicit bounded failure.

`BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.OnPullTrigger` contains exactly
one parent call. Its `OnReloadStart` override does not call the parent, and the
active child CDO is fixed to no required ammunition plus an infinite magazine,
so the generated inventory-less NPC launcher cannot enter a reload montage.

`BP_ZoeMultiGuidedMissileProjectile` is a current-game clone of the stock NPC
homing missile. It preserves the stock movement, targeting, and impact logic,
but its `GetExplosionClass` result is redirected to the isolated
`BP_ZoeWazaExplosion`. It is packaged with the launcher so `GetBulletClass`
always resolves.

## Editor and package layout

The launcher uses the one inherited stock skeletal-mesh component. That mesh
is created by the cooked stock parent and is not exposed as a child component
template in the modding kit. Before the generated launcher is passed to
`ChangeWeapon`, Lua now hides it, preloads the Zoe material and base texture,
applies slot 0, and verifies the exact material identity. It repeats the
material apply/readback after `EquipWeapon` and reveals the actor only after
that succeeds. This blocks the stock black material from becoming the first
visible launcher frame.

`T_ZoeMultiGuidedMissileLauncher_B` is cooked with `NeverStream=true`, so its
mips live in the package rather than arriving later through a separate
`.ubulk` streaming payload. No custom launcher mesh, second weapon-mesh
component, flat `M_ZoeMissilePink`, overlay, or Rig is packaged. The built
asset package is `LogicMods/ZoeSupportFire.pak`; PalSchema supplies the custom
item mapping and four-round item value.

## Palworld 1.1 migration

`BP_ZoeMultiGuidedMissileProjectile` now stores property names instead of
indices so a game update cannot shift them. Values are unchanged. See
`NativeAssets/Compatibility111/README.md`.
