# Zoe Multi-Guided Missile Launcher assets

This package is isolated under:

`/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/`

It does not replace the stock launcher assets.

## Runtime class

`/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_NPC.BP_ZoeMultiGuidedMissileLauncher_NPC_C`

## Asset chain

- `Blueprints/BP_ZoeMultiGuidedMissileLauncher_NPC`
- `Blueprints/BP_ZoeMultiGuidedMissileLauncher`
- `Meshes/SK_ZoeMultiGuidedMissileLauncher`
- `Materials/MI_ZoeMultiGuidedMissileLauncher`
- `Textures/T_ZoeMultiGuidedMissileLauncher_B`

Runtime inheritance is:

`BP_ZoeMultiGuidedMissileLauncher_NPC`
→ `BP_ZoeMultiGuidedMissileLauncher`
→ `/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_MultiGuidedMissileLauncher_NPC`

`EditorDummy/Pal/Content/Pal/Blueprint/Weapon/NPCWeapon/BP_MultiGuidedMissileLauncher_NPC.uasset`
exists only so Unreal Editor can compile that parent reference. Never put the
dummy asset in the mod PAK; the game must resolve the parent to its own stock
Blueprint at runtime.

`SK_ZoeMultiGuidedMissileLauncher` is cloned from the actual multi-guided
launcher model, `SK_Weapon_RocketLauncher_003`; do not rebuild it from the
unrelated `RocketLauncher_004` model or from primitive cube/cylinder parts.
Only its Base Color is recolored to a hot-pink base with blue-black accents. The stock
003 normal map, packed material map, skeleton, physics asset, projectile
behavior, and NPC homing missile class are reused.

The source Blueprint contains only its `WeaponMesh` SCS component. The old
`LauncherBody` and four primitive barrel components were removed. Because the
pink skeletal mesh is kept as a cooked clone, the packaging step uses
`Tools/UAssetWriter set-skeletal-mesh` after Unreal cook to bind that cooked
mesh to `WeaponMesh_GEN_VARIABLE`. This is a structural asset reference edit;
it does not alter Blueprint bytecode.

The active NPC Blueprint does not override `OnPullTrigger` or `ShootBullet`.
It inherits the stock multi-guided launcher trigger path and the stock NPC
homing missile class. PalSchema supplies `MagazineSize = 4`, and Zoe's existing
NPC combat AI pulls the same equipped weapon until its magazine is empty.

## Discarded crash path

Do not add an empty `ShootBullet` override, call `ShootBullet` directly from a
child, duplicate it in the same frame, or replace cooked Blueprint bytecode
expressions in JSON. The empty override masks the stock projectile spawn, while
the cooked-JSON replacement changed instruction sizes without recalculating
jump offsets and caused an undefined-opcode crash.

## Pak

Build the asset package as `Paks/ZoeSupportFire.pak` and deploy it to
`Pal/Content/Paks/LogicMods/ZoeSupportFire.pak`. `ModActor` remains the small
LogicMod entry asset; it does not own the missile firing loop. The weapon
Blueprint owns normal NPC launcher fire.

PalSchema separately registers the custom item key
`ZoeMultiGuidedMissileLauncher_NPC`, maps it to the custom NPC Blueprint, and
sets its magazine size to 4. The stock `MissileLauncher_NPC` remains unchanged.
