# Palworld 1.1.1 native asset compatibility

Game `1.1.1.106792`, Steam build `27405241`, Unreal Engine 5.1. Asset work was
done with `Tools/UAssetWriter` (UAssetAPI) and `repak`; the Unreal MCP editor was
not reachable. Hashes and changed files are in `PROVENANCE.json`.

## Why the mod crashed while a world loaded

A cooked asset normally stores a property as its *index* in the native class.
`PalWeaponBase` gained eight properties in 1.1, so index 67 in the defaults of
`BP_ZoePinkFragGrenadeWeapon_NPC` stopped meaning `IsUnnecessaryDynamicData` (a
bool) and started meaning `ownWeaponStaticData` (an object reference). The game
read a flag as an object and crashed. The same mechanism broke the grenade in
1.0.4 (see `../Compatibility104/README.md`).

Two AI state blueprints used by `BP_ZoeNPCAIWeaponHandle` also moved in the game
from `Combat/StateMachine/` to `Combat/State/`.

## What changed

- Every mod asset derived from a game class now stores property *names* instead
  of indices, so a later game update that adds fields cannot shift them. Twelve
  assets were converted; their values are unchanged.
- The two moved AI state references were updated.
- `ZoeSupportFire_Native_P.pak` only holds the partner icon texture and is
  unchanged.

## After the next game update

1. Read the new layout from the executable (about 30 seconds, no game start):

   ```powershell
   python Tools\GameLayout\make_usmap.py <Palworld-Win64-Shipping.exe> NativeAssets\Compatibility111\Pal-1.1.1.usmap <new.usmap>
   ```

   It prints the native classes whose fields changed.
2. Check the packaged assets against the installed game:

   ```powershell
   powershell -File Tools\Test-GameAssetCompatibility.ps1 -Mappings <new.usmap>
   ```

   The check fails on index-stored properties of game classes and on references
   to game packages that no longer exist. It rejects the 0.9.57 PAK with 19
   failures and passes the current one.
3. Repair with `UAssetWriter tag-properties` (index to name storage, using the
   mapping the asset was cooked with) and `UAssetWriter rename-reference`.
4. `Scripts/zsf/combat/shooting_end.lua` stops the timers of the game's blueprint
   `BP_NPCAction_WeaponUse` by name: `MoveToRange`, `StartShoot`,
   `RequestEndAction`. If the update renames them, Zoe punches with empty hands
   again. A missing `RequestEndAction` is logged as `zoe_shooting_end_unwatched`.

`Pal-1.1.1.usmap` was made with step 1. Blueprint-only types are not in the
executable and were carried over from `Pal-1.0.4.usmap`. The mapping is a
development input and is not part of the Workshop package.
