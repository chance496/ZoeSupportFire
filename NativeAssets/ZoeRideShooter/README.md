# Zoe ride shooter

This artifact contains the dedicated `PalShooterComponent` used only by Zoe's
helicopter ride session.  It mirrors the stock ElecPanda arrangement: the ride
actor has a second shooter in addition to the Pal's normal combat shooter.

`BP_ZSFZoeRideShooter` has one explicit weapon-animation mapping:

- `/Game/Mods/ZoeSupportFire/Weapon/BP_ZSFZoeUniqueRideWeapon.BP_ZSFZoeUniqueRideWeapon_C`
- `/Game/Mods/ZoeSupportFire/Ride/BP_ZSFZoeRideShooterAnime.BP_ZSFZoeRideShooterAnime_C`

The Lua service creates this component before the ride marker and keeps it for
the Zoe actor's lifetime.  A mounted session accepts the marker weapon only
when it is owned by this exact shooter class.  It does not borrow or replace
Zoe's ordinary combat shooter.

`BP_ZSFZoeRideShooterAnime` is intentionally a minimal derived animation asset.
Zoe's character mesh is hidden while mounted, and the stock ElecPanda-specific
animation asset is not part of the mod source project.

Directories:

- `EditorSource`: editable uncooked Blueprint sources.
- `Pal`: cooked files copied into the LogicMods PAK.
- `BuildJson`: UAssetAPI inspection output used by release validation.
