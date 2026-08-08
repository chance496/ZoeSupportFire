from __future__ import annotations

import argparse
import struct
from pathlib import Path

from PIL import Image


def dxt1_mip_size(width: int, height: int) -> int:
    return max(1, (width + 3) // 4) * max(1, (height + 3) // 4) * 8


def infer_layout(payload_size: int) -> tuple[int, int]:
    for edge in (8192, 4096, 2048, 1024, 512, 256, 128):
        remaining = payload_size
        mip_count = 0
        width = height = edge
        while remaining >= dxt1_mip_size(width, height):
            remaining -= dxt1_mip_size(width, height)
            mip_count += 1
            if width == 1 and height == 1:
                break
            width = max(1, width // 2)
            height = max(1, height // 2)
        if remaining == 0 and mip_count > 0:
            return edge, mip_count
    raise ValueError(f"Could not infer a square DXT1 mip layout from {payload_size} bytes")


def dds_header(width: int, height: int, mip_count: int, linear_size: int) -> bytes:
    flags = 0x0002100F
    caps = 0x00401008 if mip_count > 1 else 0x00001000
    header = struct.pack(
        "<I6I11I",
        124,
        flags,
        height,
        width,
        linear_size,
        0,
        mip_count,
        *([0] * 11),
    )
    pixel_format = struct.pack(
        "<II4s5I",
        32,
        0x00000004,
        b"DXT1",
        0,
        0,
        0,
        0,
        0,
    )
    caps_block = struct.pack("<5I", caps, 0, 0, 0, 0)
    return b"DDS " + header + pixel_format + caps_block


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_ubulk", type=Path)
    parser.add_argument("output_png", type=Path)
    args = parser.parse_args()

    payload = args.input_ubulk.read_bytes()
    edge, mip_count = infer_layout(len(payload))
    header = dds_header(edge, edge, mip_count, dxt1_mip_size(edge, edge))
    args.output_png.parent.mkdir(parents=True, exist_ok=True)
    dds_path = args.output_png.with_suffix(".dds")
    dds_path.write_bytes(header + payload)
    with Image.open(dds_path) as image:
        image.convert("RGBA").save(args.output_png)
    print(f"Extracted {edge}x{edge} DXT1 texture with {mip_count} mips to {args.output_png}")


if __name__ == "__main__":
    main()
