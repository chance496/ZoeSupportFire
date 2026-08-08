from __future__ import annotations

import argparse
import json
from pathlib import Path


def replace_strings(value: object, replacements: list[tuple[str, str]]) -> object:
    if isinstance(value, str):
        for old, new in replacements:
            if value == old:
                return new
        return value
    if isinstance(value, list):
        return [replace_strings(entry, replacements) for entry in value]
    if isinstance(value, dict):
        return {
            key: replace_strings(entry, replacements)
            for key, entry in value.items()
        }
    return value


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_json", type=Path)
    parser.add_argument("output_json", type=Path)
    parser.add_argument(
        "--replace",
        nargs=2,
        action="append",
        metavar=("OLD", "NEW"),
        required=True,
    )
    args = parser.parse_args()

    document = json.loads(args.input_json.read_text(encoding="utf-8"))
    replacements = [(old, new) for old, new in args.replace]
    updated = replace_strings(document, replacements)
    name_map = updated.get("NameMap")
    if isinstance(name_map, list):
        for _, new in replacements:
            if new not in name_map:
                name_map.append(new)
    args.output_json.parent.mkdir(parents=True, exist_ok=True)
    args.output_json.write_text(
        json.dumps(updated, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(f"Cloned JSON to {args.output_json}")


if __name__ == "__main__":
    main()
