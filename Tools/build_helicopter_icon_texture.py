from __future__ import annotations

import argparse
import shutil
from pathlib import Path

from PIL import Image


TEXTURE_SIZE = 128
DXT5_PAYLOAD_SIZE = TEXTURE_SIZE * TEXTURE_SIZE
MIP_TRAILER_SIZE = 24
UEXP_FOOTER = bytes.fromhex("c1832a9e")


def build_texture(
    source_uasset: Path,
    source_uexp: Path,
    icon_png: Path,
    output_directory: Path,
) -> None:
    output_directory.mkdir(parents=True, exist_ok=True)

    resized_icon = Image.open(icon_png).convert("RGBA").resize(
        (TEXTURE_SIZE, TEXTURE_SIZE),
        Image.Resampling.LANCZOS,
    )
    preview_path = output_directory / "T_ZoeSupportFire_HelicopterIcon.preview.png"
    resized_icon.save(preview_path)

    dds_path = output_directory / "T_ZoeSupportFire_HelicopterIcon.dds"
    resized_icon.save(dds_path, format="DDS", pixel_format="DXT5")
    dds_bytes = dds_path.read_bytes()
    if dds_bytes[:4] != b"DDS ":
        raise ValueError("Pillow did not produce a DDS file")

    dxt5_payload = dds_bytes[128:]
    if len(dxt5_payload) != DXT5_PAYLOAD_SIZE:
        raise ValueError(
            f"Expected a {DXT5_PAYLOAD_SIZE}-byte DXT5 payload, "
            f"got {len(dxt5_payload)} bytes"
        )

    source_bytes = bytearray(source_uexp.read_bytes())
    if source_bytes[-4:] != UEXP_FOOTER:
        raise ValueError("Unexpected UEXP footer")

    export_bytes = source_bytes[:-4]
    texture_data_offset = (
        len(export_bytes)
        - MIP_TRAILER_SIZE
        - DXT5_PAYLOAD_SIZE
    )
    if texture_data_offset != 125:
        raise ValueError(
            f"Unexpected Texture2D header size {texture_data_offset}; expected 125"
        )

    texture_data_end = texture_data_offset + DXT5_PAYLOAD_SIZE
    export_bytes[texture_data_offset:texture_data_end] = dxt5_payload
    output_uasset = output_directory / source_uasset.name
    output_uexp = output_directory / source_uexp.name
    shutil.copy2(source_uasset, output_uasset)
    output_uexp.write_bytes(export_bytes + UEXP_FOOTER)

    if output_uexp.stat().st_size != source_uexp.stat().st_size:
        raise ValueError("Patched UEXP size does not match the source")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source_uasset", type=Path)
    parser.add_argument("source_uexp", type=Path)
    parser.add_argument("icon_png", type=Path)
    parser.add_argument("output_directory", type=Path)
    arguments = parser.parse_args()
    build_texture(
        arguments.source_uasset,
        arguments.source_uexp,
        arguments.icon_png,
        arguments.output_directory,
    )


if __name__ == "__main__":
    main()
