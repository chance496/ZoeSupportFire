#!/usr/bin/env python3
"""Retarget the stock rapid unique-ride weapon into ZoeSupportFire's namespace.

The source package is never modified.  The resulting Blueprint keeps the
game's proven rapid-fire implementation and unique-ride lifecycle while using
a mod-owned generated class that can be referenced by Zoe's ride marker.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any


SOURCE_PACKAGE = (
    "/Game/Pal/Blueprint/Weapon/UniqueRidePalWeapon/"
    "BP_UniqueRideWeapon_Minigun"
)
SOURCE_NAME = "BP_UniqueRideWeapon_Minigun"
DESTINATION_PACKAGE = (
    "/Game/Mods/ZoeSupportFire/Weapon/BP_ZSFZoeUniqueRideWeapon"
)
DESTINATION_NAME = "BP_ZSFZoeUniqueRideWeapon"


def replace_strings(value: Any) -> Any:
    if isinstance(value, str):
        return value.replace(SOURCE_PACKAGE, DESTINATION_PACKAGE).replace(
            SOURCE_NAME, DESTINATION_NAME
        )
    if isinstance(value, list):
        return [replace_strings(item) for item in value]
    if isinstance(value, dict):
        return {key: replace_strings(item) for key, item in value.items()}
    return value


def validate(document: dict[str, Any]) -> None:
    serialized = json.dumps(document, ensure_ascii=False)
    if SOURCE_PACKAGE in serialized or SOURCE_NAME in serialized:
        raise ValueError("stock minigun self-reference remains after retargeting")

    name_map = set(document.get("NameMap", []))
    required_names = {
        DESTINATION_PACKAGE,
        f"{DESTINATION_NAME}_C",
        f"Default__{DESTINATION_NAME}_C",
        f"ExecuteUbergraph_{DESTINATION_NAME}",
        "BP_UniqueRideWeapon_RapidBase_C",
        "BP_ThunderBullet_C",
        "OnPullTrigger",
        "OnReleaseTrigger",
        "ShootBulletBP",
        "GetBulletClass",
        "GetMuzzleLocation",
        "GetMuzzleRotation",
    }
    missing_names = sorted(required_names - name_map)
    if missing_names:
        raise ValueError(f"retargeted asset is missing names: {missing_names}")

    export_names = {
        str(export.get("ObjectName", "")) for export in document.get("Exports", [])
    }
    required_exports = {
        f"{DESTINATION_NAME}_C",
        f"Default__{DESTINATION_NAME}_C",
        "OnPullTrigger",
        "OnReleaseTrigger",
        "ShootBulletBP",
        "GetBulletClass",
        "GetMuzzleLocation",
        "GetMuzzleRotation",
    }
    missing_exports = sorted(required_exports - export_names)
    if missing_exports:
        raise ValueError(f"retargeted asset is missing exports: {missing_exports}")

    imports = document.get("Imports", [])
    import_names = {str(entry.get("ObjectName", "")) for entry in imports}
    for required_import in ("BP_UniqueRideWeapon_RapidBase_C", "BP_ThunderBullet_C"):
        if required_import not in import_names:
            raise ValueError(f"retargeted asset is missing import: {required_import}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("source_json", type=Path)
    parser.add_argument("output_json", type=Path)
    args = parser.parse_args()

    with args.source_json.open("r", encoding="utf-8-sig") as handle:
        source = json.load(handle)
    retargeted = replace_strings(source)
    validate(retargeted)

    args.output_json.parent.mkdir(parents=True, exist_ok=True)
    with args.output_json.open("w", encoding="utf-8", newline="\n") as handle:
        json.dump(retargeted, handle, ensure_ascii=False, indent=2)
        handle.write("\n")
    print(args.output_json)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
