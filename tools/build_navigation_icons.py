"""Prefilter KAIRO's original Universal navigation artwork for small displays."""

import argparse
import zlib

if __package__:
    from .build_utility_icons import inlay_color, inlay_light
else:
    from build_utility_icons import inlay_color, inlay_light
from pathlib import Path

from PIL import Image, ImageChops, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "kairo-modules" / "system" / "assets" / "navigation-icons-v2.bgra"
SOURCE_PIXELS = 128
SOURCE_STRIDE = SOURCE_PIXELS ** 2 * 4
SOURCE_TILES = (0, 1, 4, 21, 22, 23, 8, 5, 25, 2, 3)
FAVORITES_TILE = SOURCE_TILES.index(25)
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


def original_bank(bank):
    sources = []
    for hue in range(13):
        for dark in range(2):
            for opacity in range(50, 101, 10):
                file = bank / f"{hue}-{dark}-{opacity}.bgra"
                data = file.read_bytes()
                if len(data) != 27 * SOURCE_STRIDE:
                    raise ValueError(f"Unexpected Universal bank size: {file}")
                sources.append([data[i * SOURCE_STRIDE:(i + 1) * SOURCE_STRIDE] for i in SOURCE_TILES])
    return b"".join(resize_tile(source, size) for size in SIZES
                    for bank in sources for source in bank)


SOURCE = ROOT / "tools" / "icon-artwork" / "navigation.bgra.z"


def extract_source(atlas):
    """Preserve the exact monochrome tiles and recover accent coverage from the original red/cyan pair."""
    result = bytearray()
    offset = 0
    for size in SIZES:
        stride = size * size * 4 * len(SOURCE_TILES)
        def bank(index):
            start = offset + index * stride
            return atlas[start:start + stride]
        red, cyan, gray = bank(5), bank(77), bank(149)
        for i in range(0, stride, 4):
            alpha = gray[i + 3]
            if not alpha:
                result.append(0)
                continue
            # Ignore rounding noise on static silver (including Video profiles).
            delta = max(abs(red[i+c] - cyan[i+c]) for c in range(3))
            coverage = min(220, round(max(0, delta - 2) * 1750 / alpha))
            result.append(coverage)
        result.extend(atlas[offset + 144*stride:offset + 156*stride])
        offset += 156 * stride
    if offset != len(atlas):
        raise ValueError("Unexpected original navigation atlas size")
    SOURCE.write_bytes(zlib.compress(result, 9))


def build_navigation():
    data = zlib.decompress(SOURCE.read_bytes())
    offset = 0
    tables = [bytes(round(c * opacity / 100) for c in range(256))
              for opacity in range(50, 101, 10)]
    with OUTPUT.open("wb") as atlas:
        for size in SIZES:
            count = size * size * len(SOURCE_TILES)
            stride = count * 4
            mask = data[offset:offset + count]
            offset += count
            original = data[offset:offset + 12 * stride]
            offset += 12 * stride
            # Neutral graphite plate and silver rim. Remove the olive cast
            # before tinting so the shared monochrome and focused banks agree.
            original = bytearray(original)
            for bank in (5, 11):
                tile = bank * stride + SOURCE_TILES.index(8) * size * size * 4
                for pos in range(tile, tile + size * size * 4, 4):
                    blue, green, red, alpha = original[pos:pos+4]
                    if not alpha:
                        continue
                    level = (red + 2 * green + blue) / 4
                    shade = max(0, min(1, (0.58 - level / alpha) / 0.30))
                    value = round(level * (1 - 0.31 * shade))
                    original[pos:pos+3] = bytes([value]) * 3
            mask = bytearray(mask)
            # The Library book's olive leather is baked into the neutral art.
            # Use its green excess as coverage so the silver binding stays intact.
            leather = set()
            for j in range(SOURCE_TILES.index(0) * size * size, (SOURCE_TILES.index(0) + 1) * size * size):
                pos = j * 4
                b, g, r, _ = original[5*stride+pos:5*stride+pos+4]
                excess = g - max(r, b)
                if excess <= 0:
                    continue
                for bank in (5, 11):
                    start = bank * stride + pos
                    blue, green, red = original[start:start+3]
                    level = (blue + 2 * green + red + 2) // 4
                    original[start:start+3] = bytes([level]) * 3
                mask[j] = max(mask[j], min(108, excess * 18))
                leather.add(j)
            # Reconstruct the three slider inlays from the neutral master.
            # The old difference mask also picked up the brushed black panel.
            sliders = []
            start = SOURCE_TILES.index(8) * size * size
            for j in range(size * size):
                x = (j % size + .5) * 80 / size
                y = (j // size + .5) * 80 / size
                cx, cy = min(((22, 47), (40, 29), (58, 42)),
                             key=lambda p: max(abs(x - p[0]) - 6.6, abs(y - p[1]) - 5.5))
                distance = max(abs(x - cx) - 6.6, abs(y - cy) - 5.5)
                # The three polished rails share their knobs' accent. Limit
                # coverage to the raised metal, including on the small mips.
                rail = max(min(abs(x - cx) for cx in (22, 40.4, 58.8)) - 1.35,
                           abs(y - 41.5) - 24)
                knob = distance <= rail
                distance = min(distance, rail)
                strength = max(0, min(1, .5 - distance * size / 80))
                gray = original[5 * stride + (start + j) * 4]
                mask[start + j] = 0
                strength *= max(0, min(1, (gray - 65) / 45))
                if not strength:
                    continue
                # Sample the star's painted face, stopping short of its rim.
                # Each knob gets a central glint. Run the same gradient along
                # the rails so the ends fall into shadow against the plate.
                dx = (x - cx) / 6.6 if knob else (y - 41.5) / 27
                dy = (y - cy) / 5.5 if knob else 0
                sx = int((40 + 14 * dx) * size / 80)
                sy = int((40 + 8 * dy) * size / 80)
                ref = 4 * (FAVORITES_TILE * size * size + sy * size + sx)
                # Keep the engraving and glints of the original metal.
                relief = max(-18, min(30, (gray - (150 if knob else 205)) * .32))
                sliders.append((4 * (start + j), ref, strength, relief))
            # Precompute the changes once per size, including antialiased edges.
            pixels = []
            for i, strength in enumerate(mask):
                if not strength:
                    continue
                pos = i * 4
                b, g, r, a = original[5*stride+pos:5*stride+pos+4]
                gray = (r + g + b) / (3 * a)
                favorite = i // (size * size) == FAVORITES_TILE
                light = gray if i in leather else inlay_light(gray)
                if favorite:
                    light += 0.15 * (0.70 - gray)
                pixels.append((pos, strength / 255, light - gray, favorite))
            for hue in range(12):
                channels = inlay_color(hue)
                star = inlay_color(hue, favorite=True)
                for dark in range(2):
                    start = (5 + 6*dark) * stride
                    base = bytearray(original[start:start + stride])
                    scale = 0.75 if dark else 1
                    for pos, coverage, lift, favorite in pixels:
                        alpha = base[pos + 3]
                        for c, tint in enumerate(star if favorite else channels):
                            change = alpha * coverage * scale * (lift + tint)
                            base[pos+c] = max(0, min(alpha, round(base[pos+c] + change)))
                    for pos, ref, strength, relief in sliders:
                        for c in range(3):
                            metal = base[pos+c]
                            paint = base[ref+c] + relief * scale
                            base[pos+c] = max(0, min(base[pos+3], round(metal + strength * (paint - metal))))
                    # The silver clapperboard is byte-identical across all
                    # hues. Store it once in the neutral bank at every size.
                    start = SOURCE_TILES.index(5) * size * size * 4
                    end = start + size * size * 4
                    if base[start:end] != original[(5+6*dark)*stride+start:(5+6*dark)*stride+end]:
                        raise ValueError("Clapperboard now needs its own tint")
                    del base[start:end]
                    for table in tables:
                        atlas.write(base.translate(table))
            for dark in range(2):
                start = (5 + 6*dark) * stride
                for table in tables:
                    atlas.write(original[start:start + stride].translate(table))
    if offset != len(data):
        raise ValueError("Invalid navigation source")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bank", nargs="?", type=Path, help="Reimport original r5.9-navigation/assets/icons/Universal")
    parser.add_argument("--original-atlas", type=Path, help="Reimport the unmodified navigation-icons-v2.bgra")
    args = parser.parse_args()
    if args.bank:
        extract_source(original_bank(args.bank))
    elif args.original_atlas:
        extract_source(args.original_atlas.read_bytes())
    build_navigation()


if __name__ == "__main__":
    main()
