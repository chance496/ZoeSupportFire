# Zoe helicopter visual proxy

This directory contains the Windows-cooked output for
`/Game/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy`.

- Parent: `Actor`
- Components: `DefaultSceneRoot`, `HelicopterVisual`
- No CharacterMovement, capsule, AIController, camera, input mapping, or weapon
- Stock `SK_AttackHelicopter` and `AS_AttackHelicopter` are resolved from the
  installed game and assigned only to the spawned component at runtime.
- The 2026-08-15 graph keeps velocity-driven tilt and turns toward the local
  player's ControlRotation yaw only while horizontal speed exceeds 25 uu/s.
- Editor compile/save and 14 structural checks passed on 2026-08-15.
- The incremental cook emitted this one changed package. The commandlet still
  returned 1 because the modding kit cannot scan the imported unversioned
  `AS_AttackHelicopter` and `SK_AttackHelicopter` source assets; the generated
  package was verified by function markers and exact post-PAK hashes.

Current hashes:

- Editor source: `F6E321644507B574E9B06C69EEA583596898C0FD7D173C32AE4CAAA0AC4E9568`
- Cooked `.uasset`: `A59069FC4453476614EC91EDF5044220829778DC0303125F7A31F636E1282859`
- Cooked `.uexp`: `18B36CFBD87D4B78106E85AED9CC61C0408CE363994529962AB8F5B997BDDF20`

`Tools/Build-HelicopterLogicPak.ps1` is the only release path for these files.
They must not be added to `ZoeSupportFire_Native_P.pak`.
