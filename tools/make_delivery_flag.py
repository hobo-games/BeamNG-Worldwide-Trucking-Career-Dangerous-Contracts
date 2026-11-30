"""Generate the shared delivery flag atlas and the stock pole's yellow sleeve."""

import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ASSETS = Path(__file__).resolve().parents[1] / "mod/earth_freight/art/shapes/earthFreight"
YELLOW = (255, 220, 0)
BLACK = (12, 12, 9)
# Ink bounds fit the intersection of both faces of both meshes, including
# the curved stock tip and the clipped corners of the fallback.
WORDS = [
    ("DELIVERIES", (145, 63, 879, 173)),
    ("HERE", (135, 173, 889, 375)),
]


def paint_word(draw, font_path, word, box):
    x0, y0, x1, y1 = box
    for size in range(y1 - y0 + 100, 0, -1):
        font = ImageFont.truetype(font_path, size)
        left, top, right, bottom = draw.textbbox((0, 0), word, font=font)
        if right - left <= x1 - x0 and bottom - top <= y1 - y0:
            x = (x0 + x1 - left - right) // 2
            y = (y0 + y1 - top - bottom) // 2
            draw.text((x, y), word, font=font, fill=BLACK)
            return


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font", type=Path, default=Path("C:/Windows/Fonts/ariblk.ttf"))
    args = parser.parse_args()

    fabric = Image.new("RGB", (1024, 432), YELLOW)
    draw = ImageDraw.Draw(fabric)
    for word, box in WORDS:
        paint_word(draw, args.font, word, box)
    fabric.save(ASSETS / "delivery_flag.color.png")

    sleeve = Image.new("RGB", (256, 16), YELLOW)
    # The derived mesh uses U = clamp(x * 4, 0, 1). The sleeve starts just
    # outside the straight support's 4.3 cm maximum positive x coordinate.
    ImageDraw.Draw(sleeve).rectangle((0, 0, 47, 15), fill=(38, 38, 36))
    sleeve.save(ASSETS / "delivery_flag_sleeve.color.png")


if __name__ == "__main__":
    main()
