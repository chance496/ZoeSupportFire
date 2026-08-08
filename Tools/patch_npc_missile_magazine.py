from __future__ import annotations

import argparse
import json
from pathlib import Path


TARGET_ROWS = ("MissileLauncher_NPC", "MissileLauncher_NPC_Otomo")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_json", type=Path)
    parser.add_argument("output_json", type=Path)
    parser.add_argument("--magazine-size", type=int, default=4)
    args = parser.parse_args()

    document = json.loads(args.input_json.read_text(encoding="utf-8"))
    rows = document["Exports"][0]["Table"]["Data"]
    changes: list[tuple[str, int, int]] = []

    for row_name in TARGET_ROWS:
        matches = [row for row in rows if row.get("Name") == row_name]
        if len(matches) != 1:
            raise ValueError(f"Expected one {row_name} row, found {len(matches)}")
        magazines = [
            field
            for field in matches[0]["Value"]
            if field.get("Name") == "MagazineSize"
        ]
        if len(magazines) != 1:
            raise ValueError(
                f"Expected one MagazineSize in {row_name}, found {len(magazines)}"
            )
        old_value = magazines[0]["Value"]
        if old_value != 1:
            raise ValueError(
                f"Expected {row_name} MagazineSize=1, found {old_value}"
            )
        magazines[0]["Value"] = args.magazine_size
        magazines[0]["IsZero"] = False
        changes.append((row_name, old_value, args.magazine_size))

    args.output_json.parent.mkdir(parents=True, exist_ok=True)
    args.output_json.write_text(
        json.dumps(document, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    for row_name, old_value, new_value in changes:
        print(f"{row_name}.MagazineSize: {old_value} -> {new_value}")


if __name__ == "__main__":
    main()
