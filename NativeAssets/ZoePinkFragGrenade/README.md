# Zoe pink frag grenade assets

This package is isolated under:

`/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/`

Runtime resolution is:

`BP_ZoePinkFragGrenadeWeapon_NPC`
→ `BP_ZoePinkFragGrenade_NPC`
→ `BP_ZoePinkFragGrenade`
→ `SM_ZoePinkFragGrenade`
→ `MI_ZoePinkFragGrenade`
→ `T_ZoePinkFragGrenade_D`

The three Blueprints are clones of the current-game frag-grenade weapon and
projectile classes. The NPC projectile keeps the stock fuse, movement,
collision, and damage initialization. Its `GetExplosionClass` result is
redirected to the isolated `BP_ZoeWazaExplosion`, so the configured power is
unchanged while damage calculation uses `Waza` instead of `Weapon`. The
projectile mesh chain remains redirected to the Zoe copy.

The static mesh is a cooked clone of `SM_Modern_Weapons_Grenade_01`. Its base
color texture changes the olive-drab painted body to hot pink while retaining
the stock metal hardware, labels, dirt, scratches, normal map, and packed
material map.

Lua loads `BP_ZoePinkFragGrenadeWeapon_NPC` only as the existing bridge for
resolving `GetThrowObjectClass`; grenade flight and explosion behavior remain
Blueprint-owned.

## Palworld 1.0.4 migration

The canonical cooked `BP_ZoePinkFragGrenade_NPC.uexp` includes the 1.0.4 native
movement-component property-index migration. Byte 1017 changes from `09` to
`0A`; the component still serializes 19 bytes with InitialSpeed/MaxSpeed 1500 and
bRotationFollowsVelocity false. Reusing the older header causes the current game
to reject the package with a 194-versus-19 serial-size mismatch.

See `NativeAssets/Compatibility104/README.md` for the current mapping, exact
hashes, regression fixture, and package validation. Rebuilds must retain this
canonical pair; the older ModdingKit's native property layout is insufficient
for recooking this inherited component unchanged.

## Palworld 1.1 migration

All three grenade blueprints now store property names instead of indices. In 1.1
the index stored in the defaults of `BP_ZoePinkFragGrenadeWeapon_NPC` pointed at
an object reference instead of a bool and crashed the world load. The 1.0.4 byte
patch above is superseded; the values are unchanged. See
`NativeAssets/Compatibility111/README.md`.
