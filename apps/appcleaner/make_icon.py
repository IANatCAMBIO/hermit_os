#!/usr/bin/env python3
"""
make_icon.py — build AppCleaner.icns from a square transparent PNG.

Usage: make_icon.py SOURCE.png OUTPUT.icns

The artwork is centred on a transparent 1024x1024 canvas with the margin
macOS app icons use, then every iconset size is rendered and packed with
iconutil. Needs Pillow (pip3 install pillow) and macOS iconutil.
"""

import os
import subprocess
import sys
import tempfile

from PIL import Image

CANVAS = 1024
ARTWORK = 880  # artwork edge inside the canvas; the rest is margin
SIZES = [16, 32, 128, 256, 512]  # each also written at 2x


def main():
    """Render the iconset and run iconutil; exit non-zero on failure."""
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, output = sys.argv[1], sys.argv[2]

    art = Image.open(source).convert("RGBA").resize((ARTWORK, ARTWORK), Image.LANCZOS)
    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    offset = (CANVAS - ARTWORK) // 2
    canvas.paste(art, (offset, offset), art)

    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, "AppCleaner.iconset")
        os.mkdir(iconset)
        for size in SIZES:
            canvas.resize((size, size), Image.LANCZOS).save(
                os.path.join(iconset, "icon_%dx%d.png" % (size, size)))
            canvas.resize((size * 2, size * 2), Image.LANCZOS).save(
                os.path.join(iconset, "icon_%dx%d@2x.png" % (size, size)))
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", output], check=True)


if __name__ == "__main__":
    main()
