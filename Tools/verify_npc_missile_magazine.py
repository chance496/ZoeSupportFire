from __future__ import annotations

import argparse
import json
from pathlib import Path


EXPECTED_ROWS = {"MissileLauncher_NPC", "MissileLauncher_NPC_Otomo"}


def find_magazines(document: dict[str, object]) -> dict[str, int]:
    rows = document["Exports"][0]["Table"]["Data"]
    values: dict[str, int] = {}
    for row in rows:
        row_name = row.get("Name")
        if row_name not in EXPECTED_ROWS:
            continue
        magazine = [field for field in row["Value"] if field.get("Name") == "MagazineSize"]
        if len(magazine) != 1:
            raise ValueError(f"Invalid MagazineSize field count in {row_name}")
        values[row_name] = magazine[0]["Value"]
    return values


def mask_magazines(document: dict[str, object]) -> None:
    rows = document["Exports"][0]["Table"]["Data"]
    for row in rows:
        if row.get("Name") not in EXPECTED_ROWS:
            continue
        for field in row["Value"]:
            if field.get("Name") == "MagazineSize":
                field["Value"] = "<MAGAZINE_SIZE>"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("original_json", type=Path)
    parser.add_argument("patched_json", type=Path)
    args = parser.parse_args()

    original = json.loads(args.original_json.read_text(encoding="utf-8"))
    patched = json.loads(args.patched_json.read_text(encoding="utf-8"))
    original_values = find_magazines(original)
    patched_values = find_magazines(patched)
    if original_values != {name: 1 for name in EXPECTED_ROWS}:
        raise ValueError(f"Unexpected originals: {original_values}")
    if patched_values != {name: 4 for name in EXPECTED_ROWS}:
        raise ValueError(f"Unexpected patched values: {patched_values}")

    mask_magazines(original)
    mask_magazines(patched)
    if original != patched:
        raise ValueError("The documents differ outside the two MagazineSize values")
    print("PASS: only MissileLauncher_NPC and MissileLauncher_NPC_Otomo MagazineSize changed 1 -> 4")


if __name__ == "__main__":
    main()
