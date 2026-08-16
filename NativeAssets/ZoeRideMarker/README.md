# Zoe ride marker

This directory contains the editor source, cooked Windows asset, and cooked
UAssetAPI dump for
`/Game/Mods/ZoeSupportFire/Ride/BP_ZSFZoeRideMarker`.

- Parent: `/Script/Pal.PalRideMarkerComponent`
- Generated class: `BP_ZSFZoeRideMarker_C`
- Ride position: `EPalRidePositionType::BiggerHorseRide`
- Unique ride Pal: `GrassBoss`
- Unique ride weapon:
  `/Game/Mods/ZoeSupportFire/Weapon/BP_ZSFZoeUniqueRideWeapon.BP_ZSFZoeUniqueRideWeapon_C`

The marker owns the hard class reference and is authored on
`BP_ZSFZoeRideCharacter`. It exists for the Zoe actor's lifetime. Lua only
observes this exact component and its native `WeaponActor`; it does not create,
reconfigure, detach, destroy, or call `SetRidingFlag` on the marker. Lua also
does not assign `UniqueRidePalWeaponClass`, call `SetupUniqueWeapon`, or
construct the weapon directly.

`bHiddenCharacterWhenAim` is explicitly false. The helicopter proxy owns the
mounted visuals, and the marker must not add another hidden-state transition.

The release check must verify the class import plus the CDO
`UniqueRidePalWeaponClass` and `UniqueRidePalID.Key = GrassBoss` properties in
`BuildJson` before packaging. The Pal identity is required by the native unique
ride ownership path; omitting it can leave trigger and release state detached
from Zoe's active ride session.
