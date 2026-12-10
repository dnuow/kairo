"""Bake the Universal control artwork into the BGRA atlas used by mpv."""
import colorsys
from pathlib import Path
from struct import iter_unpack

from PIL import Image, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / "tools" / "icon-artwork"
OUTPUT = ROOT / "kairo-modules" / "system" / "assets" / "control-icons-v6.bgra"
ICONS = ("stop", "trash", "search", "queue", "copy", "refresh", "dots",
         "repeat-off", "shuffle-off", "favorite-off", "favorite-on",
         "play", "pause", "prev", "next", "ff", "rew", "repeat", "repeat-one", "shuffle",
         "audio", "sub", "chapter", "fullscreen", "windowed", "info", "bookmark-add", "filter")
TINTED = ("stop", "queue", "copy", "favorite-on",
          "play", "pause", "prev", "next", "ff", "rew", "repeat", "repeat-one", "shuffle")
TILE_SIZES = (12, 16, 20, 24, 32, 44, 64)


def sprite(name, size):
    image = Image.open(ART / f"{name}.png").convert("RGBA")
    mask = Image.new("L", image.size)
    draw = ImageDraw.Draw(mask)
    # Accent the painted recesses in the artwork. The metal rims stay neutral.
    if name == "stop":
        draw.rounded_rectangle((19, 20, 107, 107), radius=4, fill=175)
    elif name == "copy":
        draw.rounded_rectangle((36, 33, 99, 113), radius=4, fill=175)
    elif name == "queue":
        for top, right in ((7, 117), (30, 117), (53, 85)):
            draw.rounded_rectangle((7, top, right, top + 7), radius=1, fill=175)
        draw.rounded_rectangle((93, 57, 121, 63), radius=1, fill=200)
        draw.rounded_rectangle((104, 46, 110, 74), radius=1, fill=200)
    elif name == "favorite-on":
        draw.polygon([(61, 22), (74, 49), (104, 51), (82, 72), (87, 99),
                      (61, 86), (35, 99), (41, 72), (19, 52), (49, 50)], fill=175)
    art_size = round(size * 0.875)
    image.thumbnail((art_size, art_size), Image.Resampling.LANCZOS)
    inlay = ART / "inlays" / f"{name}.png"
    if inlay.is_file():
        mask = Image.open(inlay).convert("L")
    else:
        mask = mask.filter(ImageFilter.GaussianBlur(1))
    mask = mask.resize(image.size, Image.Resampling.LANCZOS)
    left, top = (size - image.width) // 2, (size - image.height) // 2
    tile = Image.new("RGBA", (size, size))
    tile.alpha_composite(image, (left, top))
    accents = Image.new("L", tile.size)
    accents.paste(mask, (left, top))
    return tile, accents


def luma(rgb):
    return sum(channel * weight for channel, weight in zip(rgb, (0.2126, 0.7152, 0.0722)))


def variant(tile, accents, hue, dark, brightness):
    color = (0.5, 0.5, 0.5) if hue is None else colorsys.hsv_to_rgb(hue / 12, 1, 1)
    neutral = luma(color)
    data = bytearray()
    for (r, g, b, alpha), strength in zip(iter_unpack("4B", tile.tobytes()), accents.tobytes()):
        if alpha == 0:
            data.extend(bytes(4))
            continue
        gray = luma((r / 255, g / 255, b / 255)) * brightness
        tint = strength / 255 * 0.25 * (1 - abs(2 * gray - 1) * 0.5)
        base = 0.03 + 0.65 * gray if dark else gray
        for channel in reversed(color):
            # mpv's BGRA overlays use premultiplied alpha.
            value = base + (channel - neutral) * tint
            data.append(min(alpha, max(0, round(value * alpha))))
        data.append(alpha)
    return data


def main():
    variants = [(hue, name) for hue in range(12) for name in TINTED]
    variants.extend((None, name) for name in ICONS)
    opacity_tables = [bytes(round(channel * opacity / 100) for channel in range(256))
                      for opacity in range(50, 101, 10)]
    with OUTPUT.open("wb") as atlas:
        # Match the renderer's pixel sizes, tinted and neutral banks, contrast and opacity.
        for size in TILE_SIZES:
            tiles = {name: sprite(name, size) for name in ICONS}
            for hue, name in variants:
                brightness = 0.90 if name == "trash" else 1.0
                for dark in range(2):
                    painted = variant(*tiles[name], hue, dark, brightness)
                    for table in opacity_tables:
                        atlas.write(painted.translate(table))


if __name__ == "__main__":
    main()
