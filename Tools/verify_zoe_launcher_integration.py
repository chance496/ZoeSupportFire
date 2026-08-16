from __future__ import annotations

import argparse
import json
from pathlib import Path


SOURCE_ITEM = "MissileLauncher_NPC"
ZOE_ITEM = "ZoeMultiGuidedMissileLauncher_NPC"
ZOE_PACKAGE = (
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    "Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC"
)
ZOE_CLASS = "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"


def load(path: Path) -> dict[str, object]:
    return json.loads(path.read_text(encoding="utf-8"))


def field(row: dict[str, object], name: str) -> dict[str, object]:
    matches = [entry for entry in row["Value"] if entry.get("Name") == name]
    if len(matches) != 1:
        raise ValueError(f"Expected one {name} in {row.get('Name')}")
    return matches[0]


def verify_item(path: Path) -> None:
    rows = load(path)["Exports"][0]["Table"]["Data"]
    by_name = {row.get("Name"): row for row in rows}
    stock = by_name[SOURCE_ITEM]
    zoe = by_name[ZOE_ITEM]
    if field(stock, "MagazineSize")["Value"] != 1:
        raise ValueError(f"Stock row changed in {path}")
    if field(zoe, "MagazineSize")["Value"] != 4:
        raise ValueError(f"Zoe magazine is not 4 in {path}")
    if field(zoe, "ItemActorClass")["Value"] != ZOE_ITEM:
        raise ValueError(f"Zoe ItemActorClass mismatch in {path}")


def verify_actor(path: Path) -> None:
    rows = load(path)["Exports"][0]["Table"]["Data"]
    matches = [row for row in rows if field(row, "ClassName")["Value"] == ZOE_ITEM]
    if len(matches) != 1:
        raise ValueError(f"Expected one Zoe actor mapping, found {len(matches)}")
    actor_path = field(matches[0], "actorClass")["Value"]["AssetPath"]
    if actor_path["PackageName"] != ZOE_PACKAGE or actor_path["AssetName"] != ZOE_CLASS:
        raise ValueError(f"Zoe actor path mismatch: {actor_path}")


def verify_generator(path: Path) -> None:
    document = load(path)
    values: list[str] = []
    for export in document["Exports"]:
        for property_value in export.get("Data", []):
            if property_value.get("Name") != "WeaponIDMap":
                continue
            for enum_value, item_value in property_value["Value"]:
                if enum_value.get("Value") == "EPalWeaponType::MissileLauncher":
                    values.append(item_value.get("Value"))
    if values != [ZOE_ITEM]:
        raise ValueError(f"Unexpected Zoe generator missile mapping: {values}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("item_common", type=Path)
    parser.add_argument("item_runtime", type=Path)
    parser.add_argument("actor_table", type=Path)
    parser.add_argument("generator", type=Path)
    args = parser.parse_args()
    verify_item(args.item_common)
    verify_item(args.item_runtime)
    verify_actor(args.actor_table)
    verify_generator(args.generator)
    print("PASS: stock magazine=1; Zoe magazine=4; actor and generator mappings are exact")


if __name__ == "__main__":
    main()
