# Zoe unique ride weapon

This directory contains the design stub, reproducible build JSON, and
Windows-cooked output for
`/Game/Mods/ZoeSupportFire/Weapon/BP_ZSFZoeUniqueRideWeapon`.

- Runtime parent chain:
  `BP_UniqueRideWeapon_RapidBase_C -> PalUniqueRideWeaponBase`
- Generated class: `BP_ZSFZoeUniqueRideWeapon_C`
- Intended owner: Zoe (`GrassBoss`), shared by the helicopter and a future
  saddle implementation
- Firing contract retained from the current game's proven rapid unique-ride
  weapon: immediate shot, 0.05 second looping interval, release-trigger timer
  cancellation, native `CanUse`/hijack gate, ThunderBullet projectile, and
  socket-based muzzle transform
- The source stock package is not overridden. `BuildJson` is retargeted into
  this mod namespace by `Tools/build_zoe_unique_ride_weapon.py`.
- `EditorSource` is the original direct-native-parent design stub used to make
  the class reference available while authoring the Zoe ride marker. It is not
  the packaged firing implementation.

The cooked asset is validated by loading it back through UAssetAPI. Its class,
rapid-fire events, bullet class, muzzle functions, parent import, and absence of
the stock minigun self-package path are release checks.
