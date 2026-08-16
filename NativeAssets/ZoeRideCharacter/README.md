# Zoe ride character

This directory contains the editor source, the editor-only parent stub, the
cooked Windows payload, and a UAssetAPI dump for
`/Game/Mods/ZoeSupportFire/Ride/BP_ZSFZoeRideCharacter`.

- Runtime parent:
  `/Game/Pal/Blueprint/Character/NPC/Normal/BP_NPC_GrassBoss.BP_NPC_GrassBoss_C`
- Generated class: `BP_ZSFZoeRideCharacter_C`
- Authored component: `ZSFZoeRideMarker` (`BP_ZSFZoeRideMarker_C`)
- Component transform: location `(10, -10, 0)`, yaw `270`

`EditorParentStub` exists only so the Modding Kit can compile the child against
the exact runtime class path. It must never be packaged: the game supplies the
real `BP_NPC_GrassBoss` package. PalSchema's `npcs` loader redirects only the
GrassBoss BP class row to the mod-owned child.

The authored marker lives for the Zoe actor's lifetime. Lua may observe it and
its native `WeaponActor`, but never creates, reconfigures, detaches, destroys,
or calls `SetRidingFlag` on it.
