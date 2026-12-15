#!/usr/bin/env python3
"""Draws the desktop icons from assets/brand/icon-1024.png (needs Pillow; the .icns step needs macOS `iconutil`).

    python3 packaging/render-icons.py

Writes into assets/icons: skradle-<size>.png (16 to 512, Linux hicolor sizes, also the window and tray icon) and
skradle.ico (Windows) as a rounded square with a faint light hairline, so the black ground still reads on a dark
taskbar; skradle-macos-1024.png and skradle.icns (macOS) on Apple's template: the art at 824 of 1024 px, rounded
corners, a soft shadow below. The desktop icon is static, so all of them use the black ground.
"""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets/brand/icon-1024.png"
OUT = ROOT / "assets/icons"
PNG_SIZES = [16, 22, 24, 32, 48, 64, 128, 256, 512]
ICO_SIZES = [16, 24, 32, 48, 64, 128, 256]
RADIUS = 0.225  # of the side, as qml/Logo.qml
SS = 4


def rounded_mask(n, radius, inset=0):
    m = Image.new("L", (n * SS, n * SS), 0)
    ImageDraw.Draw(m).rounded_rectangle(
        [inset * SS, inset * SS, (n - inset) * SS - 1, (n - inset) * SS - 1], radius=radius * SS, fill=255
    )
    return m.resize((n, n), Image.LANCZOS)


def desktop(n):
    """The full-bleed rounded square at n px, with the hairline just inside the edge."""
    tile = Image.open(SRC).convert("RGBA").resize((n, n), Image.LANCZOS)
    r = n * RADIUS
    edge = max(1.0, n / 128)
    ring = ImageChops.subtract(rounded_mask(n, r), rounded_mask(n, r - edge, inset=edge))
    ring = ring.point(lambda v: v * 0.18)
    tile.alpha_composite(Image.merge("RGBA", (*[Image.new("L", (n, n), 255)] * 3, ring)))
    tile.putalpha(rounded_mask(n, r))
    return tile


def macos():
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    art_n, off = 824, 100
    art = Image.open(SRC).convert("RGBA").resize((art_n, art_n), Image.LANCZOS)
    mask = rounded_mask(art_n, art_n * RADIUS)
    shadow = Image.new("L", canvas.size, 0)
    shadow.paste(mask, (off, off + 12))
    shadow = shadow.filter(ImageFilter.GaussianBlur(12)).point(lambda v: v * 0.30)
    canvas.alpha_composite(Image.merge("RGBA", (*[Image.new("L", canvas.size, 0)] * 3, shadow)))
    art.putalpha(mask)
    canvas.alpha_composite(art, (off, off))
    return canvas


def main():
    OUT.mkdir(exist_ok=True)
    for n in PNG_SIZES:
        desktop(n).save(OUT / f"skradle-{n}.png", optimize=True)
    desktop(256).save(OUT / "skradle.ico", sizes=[(n, n) for n in ICO_SIZES], append_images=[desktop(n) for n in ICO_SIZES if n != 256])
    big = macos()
    big.save(OUT / "skradle-macos-1024.png", optimize=True)
    if sys.platform == "darwin" and shutil.which("iconutil"):
        with tempfile.TemporaryDirectory() as tmp:
            iconset = Path(tmp) / "skradle.iconset"
            iconset.mkdir()
            for n in (16, 32, 128, 256, 512):
                big.resize((n, n), Image.LANCZOS).save(iconset / f"icon_{n}x{n}.png")
                big.resize((n * 2, n * 2), Image.LANCZOS).save(iconset / f"icon_{n}x{n}@2x.png")
            subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(OUT / "skradle.icns")], check=True)
    else:
        print("skipped skradle.icns: needs macOS iconutil")
    print("wrote the desktop icons to", OUT)


if __name__ == "__main__":
    main()
