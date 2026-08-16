from __future__ import annotations

import argparse
import base64
import json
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


def read_inline_dxt1(extras: bytes, source: Path) -> tuple[bytes, int, int]:
    pixel_format = b"PF_DXT1\0"
    format_offset = extras.find(pixel_format)
    if format_offset < 4:
        raise ValueError(f"No inline PF_DXT1 platform data found in {source}")
    (format_length,) = struct.unpack_from("<I", extras, format_offset - 4)
    if format_length != len(pixel_format):
        raise ValueError(f"Unexpected pixel-format name length: {format_length}")

    cursor = format_offset + len(pixel_format)
    first_mip, mip_count = struct.unpack_from("<II", extras, cursor)
    cursor += 8
    if first_mip != 0 or mip_count <= 0:
        raise ValueError(
            f"Unsupported inline mip range: first={first_mip}, count={mip_count}"
        )

    payload = bytearray()
    edge = None
    for mip_index in range(mip_count):
        bulk_flags, element_count, size_on_disk, _payload_offset = struct.unpack_from(
            "<IIIQ", extras, cursor
        )
        cursor += 20
        if element_count != size_on_disk or size_on_disk <= 0:
            raise ValueError(
                f"Unsupported mip {mip_index} bulk payload: "
                f"flags=0x{bulk_flags:X}, elements={element_count}, "
                f"disk={size_on_disk}"
            )
        end = cursor + size_on_disk
        if end > len(extras):
            raise ValueError(f"Mip {mip_index} exceeds the export Extras payload")
        payload.extend(extras[cursor:end])
        cursor = end

        width, height, depth = struct.unpack_from("<III", extras, cursor)
        cursor += 12
        if width != height or depth != 1:
            raise ValueError(
                f"Expected a square 2D mip, got {width}x{height}x{depth}"
            )
        if edge is None:
            edge = width
        expected_edge = max(1, edge >> mip_index)
        if width != expected_edge or size_on_disk != dxt1_mip_size(width, height):
            raise ValueError(
                f"Unexpected mip {mip_index}: {width}x{height}, {size_on_disk} bytes"
            )

    assert edge is not None
    return bytes(payload), edge, mip_count


def read_uassetapi_inline_dxt1(path: Path) -> tuple[bytes, int, int]:
    document = json.loads(path.read_text(encoding="utf-8-sig"))
    exports = document.get("Exports", [])
    export = next((item for item in exports if item.get("Extras")), None)
    if export is None:
        raise ValueError(f"No export Extras payload found in {path}")
    return read_inline_dxt1(base64.b64decode(export["Extras"]), path)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "input_texture",
        type=Path,
        help=(
            "Raw DXT1 mip payload (.ubulk), cooked export (.uexp), "
            "or UAssetAPI texture dump (.json)"
        ),
    )
    parser.add_argument("output_png", type=Path)
    args = parser.parse_args()

    if args.input_texture.suffix.lower() == ".json":
        payload, edge, mip_count = read_uassetapi_inline_dxt1(args.input_texture)
    elif args.input_texture.suffix.lower() == ".uexp":
        payload, edge, mip_count = read_inline_dxt1(
            args.input_texture.read_bytes(), args.input_texture
        )
    else:
        payload = args.input_texture.read_bytes()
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
