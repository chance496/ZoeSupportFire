from __future__ import annotations

import argparse
import colorsys
from pathlib import Path

from PIL import Image


def recolor_pixel(red: int, green: int, blue: int, alpha: int) -> tuple[int, int, int, int]:
    r = red / 255.0
    g = green / 255.0
    b = blue / 255.0
    hue, saturation, value = colorsys.rgb_to_hsv(r, g, b)
    hue_degrees = hue * 360.0

    # The stock frag grenade uses low-value olive drab paint. Recolor only
    # that paint family so the steel hardware, white labels, scratches, and
    # baked dirt remain readable on the Zoe variant.
    is_olive_paint = (
        34.0 <= hue_degrees <= 125.0
        and 0.075 <= saturation <= 0.72
        and 0.045 <= value <= 0.72
    )
    if not is_olive_paint:
        return red, green, blue, alpha

    target_hue = 328.0 / 360.0
    target_saturation = min(0.98, max(0.84, saturation * 2.25))
    target_value = min(0.94, max(0.16, value * 1.48))
    nr, ng, nb = colorsys.hsv_to_rgb(
        target_hue,
        target_saturation,
        target_value,
    )
    return round(nr * 255), round(ng * 255), round(nb * 255), alpha


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_png", type=Path)
    parser.add_argument("output_png", type=Path)
    args = parser.parse_args()

    with Image.open(args.input_png) as source:
        image = source.convert("RGBA")

    pixels = image.load()
    changed = 0
    for y in range(image.height):
        for x in range(image.width):
            original = pixels[x, y]
            updated = recolor_pixel(*original)
            if updated != original:
                pixels[x, y] = updated
                changed += 1

    args.output_png.parent.mkdir(parents=True, exist_ok=True)
    image.save(args.output_png)
    total = image.width * image.height
    print(
        f"Recolored {changed}/{total} pixels "
        f"({changed / total:.2%}) to {args.output_png}"
    )


if __name__ == "__main__":
    main()
