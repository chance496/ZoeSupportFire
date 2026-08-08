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
collision, damage initialization, and NPC explosion class. Only the projectile
mesh chain is redirected to the Zoe copy.

The static mesh is a cooked clone of `SM_Modern_Weapons_Grenade_01`. Its base
color texture changes the olive-drab painted body to hot pink while retaining
the stock metal hardware, labels, dirt, scratches, normal map, and packed
material map.

Lua loads `BP_ZoePinkFragGrenadeWeapon_NPC` only as the existing bridge for
resolving `GetThrowObjectClass`; grenade flight and explosion behavior remain
Blueprint-owned.
