from __future__ import annotations

import argparse
import copy
import json
from pathlib import Path


SOURCE_ITEM = "MissileLauncher_NPC"
ZOE_ITEM = "ZoeMultiGuidedMissileLauncher_NPC"
ZOE_PACKAGE = (
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    "Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC"
)
ZOE_CLASS = "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
LEGACY_DIRECT_NAMES = {
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    "Blueprints/BP_ZoeMultiGuidedMissileLauncher_NPC",
    "BP_ZoeMultiGuidedMissileLauncher_NPC_C",
}


def field(row: dict[str, object], name: str) -> dict[str, object]:
    matches = [entry for entry in row["Value"] if entry.get("Name") == name]
    if len(matches) != 1:
        raise ValueError(f"Expected one {name} field, found {len(matches)}")
    return matches[0]


def add_name(document: dict[str, object], value: str) -> None:
    if value not in document["NameMap"]:
        document["NameMap"].append(value)


def patch_item_table(document: dict[str, object]) -> None:
    rows = document["Exports"][0]["Table"]["Data"]
    if any(row.get("Name") == ZOE_ITEM for row in rows):
        raise ValueError(f"{ZOE_ITEM} already exists")
    sources = [row for row in rows if row.get("Name") == SOURCE_ITEM]
    if len(sources) != 1:
        raise ValueError(f"Expected one {SOURCE_ITEM} row, found {len(sources)}")
    row = copy.deepcopy(sources[0])
    row["Name"] = ZOE_ITEM
    field(row, "ItemActorClass")["Value"] = ZOE_ITEM
    magazine = field(row, "MagazineSize")
    magazine["Value"] = 4
    magazine["IsZero"] = False
    row_hash = field(row, "Editor_RowNameHash")
    row_hash["Value"] = 0
    row_hash["IsZero"] = True
    rows.append(row)
    add_name(document, ZOE_ITEM)


def patch_actor_table(document: dict[str, object]) -> None:
    rows = document["Exports"][0]["Table"]["Data"]
    sources = [row for row in rows if field(row, "ClassName")["Value"] == SOURCE_ITEM]
    if len(sources) != 1:
        raise ValueError(f"Expected one actor mapping for {SOURCE_ITEM}, found {len(sources)}")
    existing = [
        row for row in rows
        if field(row, "ClassName")["Value"] == ZOE_ITEM
    ]
    if len(existing) > 1:
        raise ValueError(
            f"Expected at most one actor mapping for {ZOE_ITEM}, "
            f"found {len(existing)}"
        )
    row = existing[0] if existing else copy.deepcopy(sources[0])
    if not existing:
        row["Name"] = ZOE_ITEM
        field(row, "ClassName")["Value"] = ZOE_ITEM
        rows.append(row)
    actor_path = field(row, "actorClass")["Value"]["AssetPath"]
    actor_path["PackageName"] = ZOE_PACKAGE
    actor_path["AssetName"] = ZOE_CLASS
    document["NameMap"] = [
        value for value in document["NameMap"]
        if value not in LEGACY_DIRECT_NAMES
    ]
    for value in (ZOE_ITEM, ZOE_PACKAGE, ZOE_CLASS):
        add_name(document, value)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("item", "actor"))
    parser.add_argument("input_json", type=Path)
    parser.add_argument("output_json", type=Path)
    args = parser.parse_args()

    document = json.loads(args.input_json.read_text(encoding="utf-8"))
    if args.mode == "item":
        patch_item_table(document)
    else:
        patch_actor_table(document)
    args.output_json.parent.mkdir(parents=True, exist_ok=True)
    args.output_json.write_text(
        json.dumps(document, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"Added {ZOE_ITEM} to {args.output_json}")


if __name__ == "__main__":
    main()
