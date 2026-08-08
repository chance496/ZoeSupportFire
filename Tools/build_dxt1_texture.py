from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_png", type=Path)
    parser.add_argument("output_ubulk", type=Path)
    parser.add_argument("--smallest-mip", type=int, default=128)
    args = parser.parse_args()

    with Image.open(args.input_png) as source:
        image = source.convert("RGB")
    if image.width != image.height or image.width & (image.width - 1):
        raise ValueError("Expected a square power-of-two texture")

    payload = bytearray()
    edge = image.width
    mip_count = 0
    while edge >= args.smallest_mip:
        mip = image if edge == image.width else image.resize(
            (edge, edge), Image.Resampling.LANCZOS
        )
        dds_path = args.output_ubulk.with_suffix(f".{edge}.dds")
        dds_path.parent.mkdir(parents=True, exist_ok=True)
        mip.save(dds_path, format="DDS", pixel_format="DXT1")
        dds = dds_path.read_bytes()
        if dds[:4] != b"DDS ":
            raise ValueError(f"Invalid DDS output for {edge}px mip")
        payload.extend(dds[128:])
        dds_path.unlink()
        mip_count += 1
        edge //= 2

    args.output_ubulk.write_bytes(payload)
    print(
        f"Built {mip_count} DXT1 mips ({len(payload)} bytes) "
        f"at {args.output_ubulk}"
    )


if __name__ == "__main__":
    main()
