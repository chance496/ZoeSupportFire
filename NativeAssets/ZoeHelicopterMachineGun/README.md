# Zoe helicopter machine-gun tuning

> **Retired 2026-08-25:** this clone is retained only as failure evidence and
> is no longer staged, packaged, or installed. The user test produced no
> bullets: the post-Ride type-3 replacement had no working native trigger
> ownership, its NPC dynamic-data pointer was null, and same-type restoration
> degraded. The active candidate instead equips the stock
> `BP_GatlingGun_NPC_GrassBoss` (weapon type 11) before Native Ride, uses only
> the native infinite-magazine flag, and restores Zoe's ordinary type-3 rifle
> across the type boundary.

This is a mod-owned clone of the current-game package
`/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss`, deployed
as `/Game/Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFHelicopterMachineGun`.
It preserves the proven normal Zoe `PalShooterComponent`, Native Ride trigger,
projectile, muzzle, animation, and inherited sound paths. The stock Zoe rifle
package is not overlaid.

The user-provided `Better Zoe Marksmanship` reference PAK was treated only as
evidence. Compared with the stock package from the current game build, it
contains exactly two semantic changes:

- `GetDefaultBlurAngle`: `4.0 -> 2.0`
- `GetShootInterval`: `0.2 -> 0.1` seconds

It does not change damage or any sound asset. Its more machine-gun-like sound
comes from replaying the inherited assault-rifle shot sound at the shorter
interval.

This project's balanced candidate keeps stock spread and changes only:

- `GetShootInterval`: `0.2 -> 0.1` seconds (300 -> 600 RPM)
- `GetNPCWeaponDamage`: `40 -> 48` (+20% base damage)
- `GetDefaultBlurAngle`: remains `4.0`

Because the existing helicopter bonus rocket is rolled once per observed
machine-gun shot, the Lua chance is reduced from 10% to 5%. Doubling the shot
rate therefore does not double the expected rockets per second.

The dedicated `ZoeHelicopterMachineGun_NPC` item keeps the same assault-rifle
weapon type so the existing Shooter continues to own sustained fire. During
Ride, both generator type-3 maps are leased to this item and the native
`GenerateWeapn -> ChangeWeapon -> EquipWeapon` path performs the swap. Before
native GetOff, the maps and equipped actor are restored to
`ZoeAssaultRifle_NPC`.

Only the dedicated mounted weapon receives `IsInfinityMagazine = true`, so it
has bottomless fire with no reload action. The flag is cleared as restoration
begins and the whole weapon actor is replaced; ordinary ground combat remains
unchanged. This intentionally avoids the retired second-Shooter,
custom-RideMarker, and PalUniqueRideWeapon design that caused one-shot firing,
UI, dismount, and remount regressions.

Regenerate the cooked clone from the currently installed game package with:

```powershell
./Tools/Build-ZoeHelicopterMachineGun.ps1 -Force
```

The build fails closed unless the source Blueprint still has stock interval
`0.2`, damage `40`, spread `4.0`, and the expected package identity. The
generated `PROVENANCE.json` records source and output hashes.
