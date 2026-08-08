from __future__ import annotations

import argparse
import json
from pathlib import Path


SOURCE_ITEM = "MissileLauncher_NPC"
ZOE_ITEM = "ZoeMultiGuidedMissileLauncher_NPC"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_json", type=Path)
    parser.add_argument("output_json", type=Path)
    args = parser.parse_args()

    document = json.loads(args.input_json.read_text(encoding="utf-8"))
    replacements = 0
    for export in document["Exports"]:
        for property_value in export.get("Data", []):
            if property_value.get("Name") != "WeaponIDMap":
                continue
            for pair in property_value["Value"]:
                enum_value, item_value = pair
                if enum_value.get("Value") == "EPalWeaponType::MissileLauncher":
                    if item_value.get("Value") != SOURCE_ITEM:
                        raise ValueError(
                            f"Unexpected missile mapping: {item_value.get('Value')}"
                        )
                    item_value["Value"] = ZOE_ITEM
                    replacements += 1
    if replacements != 1:
        raise ValueError(f"Expected one missile mapping, changed {replacements}")
    if ZOE_ITEM not in document["NameMap"]:
        document["NameMap"].append(ZOE_ITEM)
    args.output_json.parent.mkdir(parents=True, exist_ok=True)
    args.output_json.write_text(
        json.dumps(document, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"Mapped MissileLauncher to {ZOE_ITEM}")


if __name__ == "__main__":
    main()
