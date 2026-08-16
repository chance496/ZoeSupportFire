from __future__ import annotations

import json
from pathlib import Path
from typing import Any


REPO_ROOT = Path(__file__).resolve().parents[1]
PROBE_ROOT = REPO_ROOT / "Build" / "WazaExplosionProbe"

EXPLOSION_SOURCE_PATH = (
    "/Game/Pal/Blueprint/Weapon/Explosion/BP_Explosion_Missile_Weapon"
)
EXPLOSION_DEST_PATH = (
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/"
    "BP_ZoeWazaExplosion"
)

PROJECTILE_SOURCE_PATH = (
    "/Game/Pal/Blueprint/Weapon/Bullet/Unique/"
    "BP_HomingMissile_MissileLauncher_NPC"
)
PROJECTILE_DEST_PATH = (
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    "Blueprints/BP_ZoeMultiGuidedMissileProjectile"
)

STOCK_EXPLOSION_PATH = (
    "/Game/Pal/Blueprint/Weapon/Explosion/BP_Explosion_Launcher_NPC"
)


def load_json(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise FileNotFoundError(f"Required current-game asset dump is missing: {path}")
    return json.loads(path.read_text(encoding="utf-8"))


def replace_exact(value: Any, replacements: dict[str, str]) -> Any:
    if isinstance(value, str):
        return replacements.get(value, value)
    if isinstance(value, list):
        return [replace_exact(entry, replacements) for entry in value]
    if isinstance(value, dict):
        return {
            key: replace_exact(entry, replacements)
            for key, entry in value.items()
        }
    return value


def iter_nodes(value: Any):
    if isinstance(value, dict):
        yield value
        for entry in value.values():
            yield from iter_nodes(entry)
    elif isinstance(value, list):
        for entry in value:
            yield from iter_nodes(entry)


def find_export(document: dict[str, Any], object_name: str) -> dict[str, Any]:
    matches = [
        entry
        for entry in document.get("Exports", [])
        if entry.get("ObjectName") == object_name
    ]
    if len(matches) != 1:
        raise ValueError(
            f"Expected exactly one {object_name} export, found {len(matches)}"
        )
    return matches[0]


def set_attack_type_to_waza(document: dict[str, Any]) -> None:
    function = find_export(document, "GetWeaponAttackType")
    byte_constants = [
        node
        for node in iter_nodes(function.get("ScriptBytecode", []))
        if str(node.get("$type", "")).endswith(
            "Kismet.Bytecode.Expressions.EX_ByteConst, UAssetAPI"
        )
    ]
    if len(byte_constants) != 1:
        raise ValueError(
            "GetWeaponAttackType must contain exactly one byte constant; "
            f"found {len(byte_constants)}"
        )
    if byte_constants[0].get("Value") != 1:
        raise ValueError(
            "Current weapon explosion no longer returns Weapon(1): "
            f"{byte_constants[0].get('Value')}"
        )
    byte_constants[0]["Value"] = 0


def verify_attack_type_is_waza(document: dict[str, Any]) -> None:
    function = find_export(document, "GetWeaponAttackType")
    values = [
        node.get("Value")
        for node in iter_nodes(function.get("ScriptBytecode", []))
        if str(node.get("$type", "")).endswith(
            "Kismet.Bytecode.Expressions.EX_ByteConst, UAssetAPI"
        )
    ]
    if values != [0]:
        raise ValueError(f"Dedicated explosion is not Waza(0): {values}")


def verify_projectile_explosion_class(document: dict[str, Any]) -> None:
    expected_default = "Default__BP_ZoeWazaExplosion_C"
    imports = document.get("Imports", [])
    default_matches = [
        index
        for index, entry in enumerate(imports)
        if entry.get("ObjectName") == expected_default
        and entry.get("ClassPackage") == EXPLOSION_DEST_PATH
        and entry.get("ClassName") == "BP_ZoeWazaExplosion_C"
    ]
    if len(default_matches) != 1:
        raise ValueError(
            "Projectile must import exactly one dedicated explosion CDO; "
            f"found {len(default_matches)}"
        )

    class_matches = [
        index
        for index, entry in enumerate(imports)
        if entry.get("ObjectName") == "BP_ZoeWazaExplosion_C"
        and entry.get("ClassPackage") == "/Script/Engine"
        and entry.get("ClassName") == "BlueprintGeneratedClass"
    ]
    if len(class_matches) != 1:
        raise ValueError(
            "Projectile must import exactly one dedicated explosion class; "
            f"found {len(class_matches)}"
        )
    class_import = imports[class_matches[0]]
    outer_index = class_import.get("OuterIndex")
    if not isinstance(outer_index, int) or outer_index >= 0:
        raise ValueError(
            f"Dedicated explosion class has invalid package index: {outer_index}"
        )
    package_import = imports[-outer_index - 1]
    if package_import.get("ObjectName") != EXPLOSION_DEST_PATH:
        raise ValueError(
            "Dedicated explosion class resolves to the wrong package: "
            f"{package_import.get('ObjectName')}"
        )

    expected_index = -class_matches[0] - 1
    function = find_export(document, "GetExplosionClass")
    object_constants = [
        node.get("Value")
        for node in iter_nodes(function.get("ScriptBytecode", []))
        if str(node.get("$type", "")).endswith(
            "Kismet.Bytecode.Expressions.EX_ObjectConst, UAssetAPI"
        )
    ]
    if object_constants != [expected_index]:
        raise ValueError(
            "Projectile GetExplosionClass does not return the dedicated "
            f"explosion import: {object_constants}, expected {expected_index}"
        )


def write_json(path: Path, document: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(document, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Wrote {path}")


def build_explosion() -> Path:
    source = load_json(PROBE_ROOT / "BP_Explosion_Missile_Weapon.json")
    replacements = {
        EXPLOSION_SOURCE_PATH: EXPLOSION_DEST_PATH,
        "BP_Explosion_Missile_Weapon_C": "BP_ZoeWazaExplosion_C",
        "Default__BP_Explosion_Missile_Weapon_C": (
            "Default__BP_ZoeWazaExplosion_C"
        ),
        "ExecuteUbergraph_BP_Explosion_Missile_Weapon": (
            "ExecuteUbergraph_BP_ZoeWazaExplosion"
        ),
    }
    document = replace_exact(source, replacements)
    set_attack_type_to_waza(document)
    verify_attack_type_is_waza(document)
    output = (
        REPO_ROOT
        / "NativeAssets"
        / "ZoeWazaExplosion"
        / "BuildJson"
        / "BP_ZoeWazaExplosion.json"
    )
    write_json(output, document)
    return output


def build_missile_projectile() -> Path:
    source = load_json(
        PROBE_ROOT / "BP_HomingMissile_MissileLauncher_NPC.json"
    )
    replacements = {
        PROJECTILE_SOURCE_PATH: PROJECTILE_DEST_PATH,
        "BP_HomingMissile_MissileLauncher_NPC_C": (
            "BP_ZoeMultiGuidedMissileProjectile_C"
        ),
        "Default__BP_HomingMissile_MissileLauncher_NPC_C": (
            "Default__BP_ZoeMultiGuidedMissileProjectile_C"
        ),
        STOCK_EXPLOSION_PATH: EXPLOSION_DEST_PATH,
        "BP_Explosion_Launcher_NPC_C": "BP_ZoeWazaExplosion_C",
        "Default__BP_Explosion_Launcher_NPC_C": (
            "Default__BP_ZoeWazaExplosion_C"
        ),
    }
    document = replace_exact(source, replacements)
    verify_projectile_explosion_class(document)
    output = (
        REPO_ROOT
        / "NativeAssets"
        / "ZoeMultiGuidedMissileLauncher"
        / "BuildJson"
        / "BP_ZoeMultiGuidedMissileProjectile.json"
    )
    write_json(output, document)
    return output


def main() -> None:
    explosion = build_explosion()
    projectile = build_missile_projectile()
    print(f"WAZA_ASSET_JSON PASS explosion={explosion} projectile={projectile}")


if __name__ == "__main__":
    main()
