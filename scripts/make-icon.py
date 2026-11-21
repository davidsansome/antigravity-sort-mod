#!/usr/bin/env python3
"""Generate a distinct emerald-green + orange sort-badge AppIcon.icns
from the installed Antigravity.app icon."""

import os
import subprocess
import sys
from PIL import Image, ImageDraw, ImageOps

REPO_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD_DIR = os.path.join(REPO_DIR, "build")
ORIG_ICNS = "/Applications/Antigravity.app/Contents/Resources/icon.icns"
OUT_ICNS = sys.argv[1] if len(sys.argv) > 1 else os.path.join(BUILD_DIR, "AppIcon.icns")


def main() -> None:
    os.makedirs(BUILD_DIR, exist_ok=True)
    orig_png = os.path.join(BUILD_DIR, "orig.png")

    if not os.path.exists(ORIG_ICNS):
        sys.exit(f"Could not find {ORIG_ICNS}")

    subprocess.run(
        ["sips", "-s", "format", "png", ORIG_ICNS, "--out", orig_png],
        check=True,
        stdout=subprocess.DEVNULL,
    )

    orig = Image.open(orig_png).convert("RGBA").resize((1024, 1024), Image.Resampling.LANCZOS)
    _, _, _, alpha = orig.split()

    # Recolor to emerald/teal so it is unmistakably distinct from the original icon
    gray = ImageOps.grayscale(orig.convert("RGB"))
    tinted = ImageOps.colorize(gray, black="#063B2C", mid="#10B981", white="#ECFDF5").convert("RGBA")
    blended = Image.blend(orig, tinted, 0.82)
    blended.putalpha(alpha)

    # Add an orange circular descending-sort badge in the bottom-right corner
    draw = ImageDraw.Draw(blended)
    cx, cy, rad = 755, 755, 200
    draw.ellipse((cx - rad - 18, cy - rad - 18, cx + rad + 18, cy + rad + 18), fill=(255, 255, 255, 255))
    draw.ellipse((cx - rad, cy - rad, cx + rad, cy + rad), fill=(245, 130, 11, 255))

    bar_x = cx - 108
    bar_h = 28
    bar_r = 14
    for y, w in [(cy - 82, 135), (cy - 14, 95), (cy + 54, 55)]:
        draw.rounded_rectangle((bar_x, y, bar_x + w, y + bar_h), radius=bar_r, fill=(255, 255, 255, 255))

    ax = cx + 68
    draw.rounded_rectangle((ax - 14, cy - 84, ax + 14, cy + 52), radius=12, fill=(255, 255, 255, 255))
    draw.polygon([(ax - 44, cy + 28), (ax + 44, cy + 28), (ax, cy + 88)], fill=(255, 255, 255, 255))

    iconset = os.path.join(BUILD_DIR, "AppIcon.iconset")
    os.makedirs(iconset, exist_ok=True)
    sizes = [
        (16, "icon_16x16.png"),
        (32, "icon_16x16@2x.png"),
        (32, "icon_32x32.png"),
        (64, "icon_32x32@2x.png"),
        (128, "icon_128x128.png"),
        (256, "icon_128x128@2x.png"),
        (256, "icon_256x256.png"),
        (512, "icon_256x256@2x.png"),
        (512, "icon_512x512.png"),
        (1024, "icon_512x512@2x.png"),
    ]
    for sz, fname in sizes:
        blended.resize((sz, sz), Image.Resampling.LANCZOS).save(os.path.join(iconset, fname))

    os.makedirs(os.path.dirname(os.path.abspath(OUT_ICNS)), exist_ok=True)
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", OUT_ICNS], check=True)
    print(f"Generated {OUT_ICNS}")


if __name__ == "__main__":
    main()
