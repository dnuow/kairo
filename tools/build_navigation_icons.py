"""Prefilter KAIRO's original Universal navigation artwork for small displays."""

import argparse
from pathlib import Path

from PIL import Image, ImageChops, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "kairo-modules" / "system" / "assets" / "navigation-icons-v2.bgra"
SOURCE_PIXELS = 128
SOURCE_STRIDE = SOURCE_PIXELS ** 2 * 4
SOURCE_TILES = (0, 1, 4, 21, 22, 23, 8, 5, 25, 2, 3)
SIZES = (24, 34, 40, 56, 80)


def resize_tile(source, size):
    bgra = Image.frombytes("RGBA", (SOURCE_PIXELS, SOURCE_PIXELS), source, "raw", "BGRA")
    # mpv's tiles are premultiplied. Filter the four channels directly so the
    # transparent edges do not receive a second alpha multiplication.
    red, green, blue, alpha = (
        channel.resize((size, size), Image.Resampling.LANCZOS) for channel in bgra.split()
    )
    # Recover fine metal engraving after reduction without sharpening the
    # alpha coverage that smooths the outer silhouette.
    crisp = ImageFilter.UnsharpMask(radius=0.6, percent=35, threshold=2)
    rgb = tuple(ImageChops.darker(channel.filter(crisp), alpha) for channel in (red, green, blue))
    return Image.merge("RGBA", (*rgb, alpha)).tobytes("raw", "BGRA")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bank", type=Path, help="The original r5.9-navigation/assets/icons/Universal directory")
    args = parser.parse_args()
    sources = []
    for hue in range(13):
        for dark in range(2):
            for opacity in range(50, 101, 10):
                file = args.bank / f"{hue}-{dark}-{opacity}.bgra"
                data = file.read_bytes()
                if len(data) != 27 * SOURCE_STRIDE:
                    raise ValueError(f"Unexpected Universal bank size: {file}")
                sources.append([data[i * SOURCE_STRIDE:(i + 1) * SOURCE_STRIDE] for i in SOURCE_TILES])
    with OUTPUT.open("wb") as atlas:
        for size in SIZES:
            for bank in sources:
                for source in bank:
                    atlas.write(resize_tile(source, size))


if __name__ == "__main__":
    main()
