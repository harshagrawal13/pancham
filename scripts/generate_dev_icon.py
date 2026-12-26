#!/usr/bin/env python3
"""Pancham Dev's icon: the everyday icon with a DEV band. Run it again after generate_app_icon.swift.

  pip install pillow && python3 scripts/generate_dev_icon.py path/to/a-bold-font.ttf
"""

import shutil
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

ICONS = Path(__file__).resolve().parents[1] / "Pancham/Assets.xcassets"
SOURCE, OUT = ICONS / "AppIcon.appiconset", ICONS / "AppIconDev.appiconset"

master = Image.open(SOURCE / "icon_512x512@2x.png").convert("RGBA")
size = master.width
band = Image.new("RGBA", master.size)
draw = ImageDraw.Draw(band)
top = int(size * 0.72)
draw.rectangle((0, top, size, size), fill=(38, 84, 124, 255))
draw.text((size / 2, (top + size) / 2 - size * 0.012), "DEV", anchor="mm", fill="white",
          font=ImageFont.truetype(sys.argv[1], int(size * 0.2)))
band.putalpha(ImageChops.multiply(band.getchannel("A"), master.getchannel("A")))        # keep the rounded corners
master.alpha_composite(band)

OUT.mkdir(exist_ok=True)
shutil.copy(SOURCE / "Contents.json", OUT)
for icon in SOURCE.glob("*.png"):
    px = Image.open(icon).width
    master.resize((px, px), Image.LANCZOS).save(OUT / icon.name)
