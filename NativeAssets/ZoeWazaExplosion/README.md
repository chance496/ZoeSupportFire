# Zoe Waza explosion

`BP_ZoeWazaExplosion` is isolated under:

`/Game/Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/`

It is cloned from the current-game weapon missile explosion. Its damage,
additional-effect, knockback, Niagara, and lifetime behavior are preserved.
The sole combat-formula change is `GetWeaponAttackType`: the stock source
returns `Weapon (1)`, while this dedicated class returns `Waza (0)`.

Both Zoe's homing missile projectile and dodge grenade resolve this class.
No shared Palworld explosion asset is overridden. A Zoe-specific explosion
effect can be introduced later by replacing the Niagara component asset in
this class without changing either projectile route.

## Palworld 1.1 migration

`BP_ZoeWazaExplosion` now stores property names instead of indices so a game
update cannot shift them. Values are unchanged. See
`NativeAssets/Compatibility111/README.md`.
