from __future__ import annotations

import argparse
import colorsys
from pathlib import Path

from PIL import Image


def recolor_pixel(
    red: int,
    green: int,
    blue: int,
    alpha: int,
    variant: str,
) -> tuple[int, int, int, int]:
    r = red / 255.0
    g = green / 255.0
    b = blue / 255.0
    hue, saturation, value = colorsys.rgb_to_hsv(r, g, b)
    hue_degrees = hue * 360.0

    # RocketLauncher_004 uses warm beige paint. MultiGuided's actual
    # RocketLauncher_003 skin is instead mostly low-saturation blue/gray.
    # These are the areas that formed the pink accents in the first Zoe skin.
    is_warm_paint = (
        12.0 <= hue_degrees <= 52.0
        and 0.08 <= saturation <= 0.62
        and value >= 0.075
        and red >= green >= blue
    )
    is_warning_color = (
        (hue_degrees <= 65.0 or hue_degrees >= 350.0)
        and saturation >= 0.42
        and value >= 0.22
    )
    is_blue_gray_panel = (
        not is_warning_color
        and 0.075 <= value <= 0.78
        and (
            (185.0 <= hue_degrees <= 265.0 and saturation >= 0.025)
            or (saturation <= 0.18 and value >= 0.11)
        )
    )
    was_pink_accent = is_warm_paint or is_blue_gray_panel

    # Keep orange/red safety markings and tiny near-black seams readable.
    # Bright, saturated colors outside the old pink mask are decals rather
    # than the black launcher body and should also remain untouched.
    is_black_body = (
        not is_warning_color
        and not was_pink_accent
        and value >= 0.018
        and (
            saturation <= 0.30
            or 175.0 <= hue_degrees <= 275.0
        )
    )

    if not (was_pink_accent or is_black_body):
        return red, green, blue, alpha

    pink_panels = variant == "pink-panels"
    make_pink = was_pink_accent if pink_panels else is_black_body
    if make_pink:
        # Make the selected launcher body region hot pink while preserving its
        # baked wear and lighting.
        target_hue = 328.0 / 360.0
        target_saturation = min(1.0, max(0.88, 0.94 - value * 0.12))
        target_value = min(0.82, max(0.30, 0.25 + value * 2.40))
    else:
        # Keep the remaining body as blue-black accents while preserving baked
        # wear and lighting instead of flattening it to a single color.
        target_hue = 225.0 / 360.0
        target_saturation = 0.20
        target_value = min(0.19, max(0.025, 0.025 + value * 0.15))

    nr, ng, nb = colorsys.hsv_to_rgb(target_hue, target_saturation, target_value)
    return round(nr * 255), round(ng * 255), round(nb * 255), alpha


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input_png", type=Path)
    parser.add_argument("output_png", type=Path)
    parser.add_argument(
        "--variant",
        choices=("pink-panels", "pink-body"),
        default="pink-panels",
        help=(
            "pink-panels makes the launcher exterior panels pink; "
            "pink-body keeps the inverted comparison recolor"
        ),
    )
    args = parser.parse_args()

    with Image.open(args.input_png) as source:
        image = source.convert("RGBA")
    pixels = image.load()
    changed = 0
    for y in range(image.height):
        for x in range(image.width):
            original = pixels[x, y]
            updated = recolor_pixel(*original, args.variant)
            if updated != original:
                changed += 1
                pixels[x, y] = updated

    args.output_png.parent.mkdir(parents=True, exist_ok=True)
    image.save(args.output_png)
    total = image.width * image.height
    print(
        f"Recolored {changed}/{total} pixels "
        f"({changed / total:.2%}) as {args.variant} to {args.output_png}"
    )


if __name__ == "__main__":
    main()
