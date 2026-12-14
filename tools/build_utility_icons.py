"""Bake the Universal control artwork into the BGRA atlas used by mpv."""
from pathlib import Path
import re
from struct import iter_unpack

from PIL import Image, ImageChops, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / "tools" / "icon-artwork"
OUTPUT = ROOT / "kairo-modules" / "system" / "assets" / "control-icons-v6.bgra"
ICONS = ("stop", "trash", "search", "queue", "copy", "refresh", "dots",
         "repeat-off", "shuffle-off", "favorite-off", "favorite-on",
         "play", "pause", "prev", "next", "ff", "rew", "repeat", "repeat-one", "shuffle",
         "audio", "sub", "chapter", "fullscreen", "windowed", "info", "bookmark-add", "filter")
TINTED = ("stop", "queue", "copy", "favorite-on",
          "play", "pause", "prev", "next", "ff", "rew", "repeat", "repeat-one", "shuffle", "sub",
          "info", "bookmark-add", "filter", "fullscreen", "refresh")
TILE_SIZES = (12, 16, 20, 24, 32, 44, 64)


def sprite(name, size):
    image = Image.open(ART / f"{name}.png").convert("RGBA")
    mask = Image.new("L", image.size)
    draw = ImageDraw.Draw(mask)
    # Accent the painted recesses in the artwork. The metal rims stay neutral.
    if name == "drive":
        # Isolate the LED before mip filtering. The metal housing stays neutral.
        red, green, blue, _ = image.split()
        mask = ImageChops.subtract(ImageChops.darker(green, blue), red)
        mask = mask.point(lambda v: 255 if v > 48 else 0).filter(ImageFilter.MaxFilter(5))
    elif name == "link":
        # Accent the recessed interior, leaving the edges silver.
        mask = image.convert("L").point(lambda n: 125 if 38 < n < 92 else 0)
    elif name == "server":
        for y in (40, 70, 100):
            draw.rounded_rectangle((73, y - 2, 101, y + 2), radius=2, fill=210)
            draw.ellipse((105, y - 2, 111, y + 3), fill=255)
    elif name == "send-media":
        draw.polygon([(64, 17), (89, 45), (73, 45), (73, 76), (55, 76),
                      (55, 45), (39, 45)], fill=180)
    elif name == "receive-media":
        draw.polygon([(55, 20), (73, 20), (73, 48), (89, 48), (64, 74),
                      (39, 48), (55, 48)], fill=180)
    elif name == "jams":
        # Only the foam pads follow the theme. Keep the brushed steel neutral.
        for pad in (
            [(16, 59), (20, 56), (25, 55), (31, 57), (35, 61), (38, 67),
             (38, 86), (35, 92), (30, 96), (24, 97), (29, 91), (32, 82),
             (31, 73), (28, 67), (23, 62), (19, 60)],
            [(52, 81), (52, 72), (55, 62), (60, 55), (65, 52), (70, 53),
             (75, 59), (78, 68), (77, 78), (73, 87), (68, 84), (62, 81),
             (56, 80)],
            [(49, 86), (54, 82), (61, 82), (66, 84), (72, 90), (76, 100),
             (76, 112), (72, 120), (66, 125), (60, 126), (65, 120), (67, 112),
             (66, 103), (62, 94), (57, 89), (52, 87)],
            [(90, 100), (92, 91), (97, 82), (103, 77), (108, 77), (114, 81),
             (118, 89), (118, 99), (115, 108), (110, 115), (104, 119),
             (99, 118), (94, 114), (91, 107)],
        ):
            draw.polygon(pad, fill=238)
    elif name == "watch-together":
        # Recessed slate behind the two raised silver viewers.
        draw.rounded_rectangle((9, 57, 118, 122), radius=7, fill=145)
        for x in (42, 85):
            draw.ellipse((x - 14, 63, x + 14, 91), fill=0)
            draw.rounded_rectangle((x - 20, 92, x + 20, 115), radius=9, fill=0)
            draw.rectangle((x - 20, 105, x + 20, 115), fill=0)
    elif name in ("info", "bookmark-add"):
        # Isolate the raised i (including its dot) and plus sign. The body
        # and silver bevel must be identical to the neutral artwork.
        region = (40, 23, 72, 91) if name == "info" else (22, 26, 63, 68)
        draw.rectangle(region, fill=255)
        mask = ImageChops.multiply(mask, image.convert("L").point(lambda v: 255 if v >= 150 else 0))
    elif name == "fullscreen":
        # The four L-shaped inlays sit inside the original silver bevel.
        for x, dx in ((12, 1), (111, -1)):
            for y, dy in ((12, 1), (102, -1)):
                draw.line([(x + dx * 26, y), (x, y), (x, y + dy * 26)],
                          fill=190, width=8, joint="curve")
    elif name == "filter":
        draw.polygon([(9, 9), (118, 9), (118, 21), (71, 76), (71, 100),
                      (56, 100), (56, 76), (9, 21)], fill=218)
    elif name == "sub":
        # Only the two rows of caption bars carry the accent, never the screen.
        for box in ((19, 52, 46, 60), (49, 52, 109, 60),
                    (19, 67, 78, 75), (81, 67, 109, 75)):
            draw.rounded_rectangle(box, radius=4, fill=250)
    elif name == "stop":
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
    if name in ("info", "bookmark-add"):
        mask = mask.resize(image.size, Image.Resampling.BOX)
        mask = ImageChops.multiply(mask, image.convert("L").point(lambda v: 255 if v >= 118 else 0))
    elif name == "sub" and size <= 16:
        # Pixel hinting for the notification and smallest toolbar icons.
        # Snap each caption to one row with a neutral row between them.
        mask = Image.new("L", image.size)
        face = ImageDraw.Draw(image)
        strokes = ImageDraw.Draw(mask)
        x0, x1 = 2, image.width - 3
        y0 = image.height // 2
        face.rectangle((x0, y0, x1, y0 + 2), fill=(57, 57, 57, 255))
        for y, gap in ((y0, x0 + (x1-x0+1)//3), (y0+2, x1 - (x1-x0+1)//3)):
            for left, right in ((x0, gap-1), (gap+1, x1)):
                face.line((left, y, right, y), fill=(207, 207, 207, 255))
                strokes.line((left, y, right, y), fill=250)
    elif name == "sub":
        # Test coverage after downsampling. A blurred mask alone bleeds into
        # the screen, the gaps between words, and the space between rows.
        mask = mask.resize(image.size, Image.Resampling.BOX)
        cutoff = 105 if size <= 24 else 114
        mask = ImageChops.multiply(
            mask.point(lambda m: min(255, 2 * m)),
            image.convert("L").point(lambda v: 255 if v >= cutoff else 0))
    else:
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


# The renderer and all three atlas builders use the same ordered swatches.
_icon_source = (ROOT / "kairo-modules/system/themes/icons.lua").read_text(encoding="utf8")
_swatches = _icon_source.split("local inlay_swatches={", 1)[1].split("}", 1)[0]
PASTEL_INLAYS = tuple(re.findall(r"'([0-9A-F]{6})'", _swatches))
if len(set(PASTEL_INLAYS)) != 12 or len(PASTEL_INLAYS) != 12:
    raise ValueError("Universal icons require twelve distinct accent swatches")


def inlay_color(hue, *, favorite=False):
    if hue is None:
        return (0, 0, 0)
    color = tuple(c / 255 for c in bytes.fromhex(PASTEL_INLAYS[hue]))
    gray = luma(color)
    # Match the original Universal bank's equal hue strength. Preserve the
    # pearl lightness even when a source swatch is less saturated than gold.
    span = max(color) - min(color)
    if not span:
        return (0, 0, 0)
    warm = PASTEL_INLAYS[hue] in ("F3B398", "EEC476")
    saturation = (0.23 if warm else 0.17) + (0.05 if favorite else 0)
    return tuple(saturation * (c - gray) / span for c in reversed(color))


def inlay_light(gray):
    # A pale inlay with enough shadow left to separate it from the bevel.
    return min(3.5 * gray, 0.55 + 0.21 * gray)


def play_references(tiles, size):
    # Match the flat faces to Play, preserving shading and unpainted metal.
    # Sharing has a different set of sizes. Use the nearest Play level.
    level = min(TILE_SIZES, key=lambda n: max(n / size, size / n))
    play, play_mask = tiles.get("play") or sprite("play", level)
    center = (level // 2, level // 2)
    faces = {
        "filter": (size // 2, size // 3),
        "favorite-on": (size // 2, size // 2),
        "jams": (size * 4 // 5, size * 3 // 4),  # front right foam pad
    }
    references = {}
    for name, face in faces.items():
        if name not in tiles:
            continue
        tile, mask = tiles[name]
        strength = mask.getpixel(face)
        lift = luma(play.getpixel(center)[:3]) - luma(tile.getpixel(face)[:3])
        references[name] = play_mask.getpixel(center) / strength, lift / (255 * strength)
    if "refresh" in tiles and "filter" in tiles:
        # The arrow has no flat face. Give its stroke the same paint as the
        # funnel at each mip level. Preserve the arrow's alpha and bevel.
        funnel, mask = tiles["filter"]
        face = faces["filter"]
        gray = luma(funnel.getpixel(face)[:3])
        strength = mask.getpixel(face)
        ring, _ = tiles["refresh"]
        shaded = ring.copy()
        for y in range(size):
            for x in range(size):
                pixel = ring.getpixel((x, y))
                value = round(gray + (luma(pixel[:3]) - 190) * 0.20)
                shaded.putpixel((x, y), (value, value, value, pixel[3]))
        tiles["refresh-painted"] = shaded, Image.new("L", ring.size, strength)
        references["refresh"] = references["filter"]
    return references


def variant(tile, accents, hue, dark, brightness, stroke_lift=0.0, reference=None):
    color = inlay_color(hue)
    data = bytearray()
    for (r, g, b, alpha), strength in zip(iter_unpack("4B", tile.tobytes()), accents.tobytes()):
        if alpha == 0:
            data.extend(bytes(4))
            continue
        gray = luma((r / 255, g / 255, b / 255)) * brightness
        if reference and hue is not None:
            scale, offset = reference
            gray = min(1, gray + strength * offset)
            strength *= scale
        coverage = strength / 255 if hue is not None else 0
        gray += coverage * (inlay_light(gray) + stroke_lift - gray)
        tint = coverage * (0.75 if dark else 1.0)
        base = 0.03 + 0.65 * gray if dark else gray
        for channel in color:
            # mpv's BGRA overlays use premultiplied alpha.
            value = base + channel * tint
            data.append(min(alpha, max(0, round(value * alpha))))
        data.append(alpha)
    return data


def bake(output, sizes, icons, tinted):
    variants = [(hue, name) for hue in range(12) for name in tinted]
    variants.extend((None, name) for name in icons)
    opacity_tables = [bytes(round(channel * opacity / 100) for channel in range(256))
                      for opacity in range(50, 101, 10)]
    with output.open("wb") as atlas:
        # Match the renderer's pixel sizes, tinted and neutral banks, contrast and opacity.
        for size in sizes:
            tiles = {name: sprite(name, size) for name in icons}
            references = play_references(tiles, size)
            for hue, name in variants:
                brightness = 0.90 if name == "trash" else 1.0
                # Thin caption strokes need a small contrast lift on graphite.
                stroke_lift = 0.07 if name == "sub" else 0.0
                for dark in range(2):
                    art = "refresh-painted" if name == "refresh" and hue is not None else name
                    painted = variant(*tiles[art], hue, dark, brightness, stroke_lift,
                                      references.get(name))
                    for table in opacity_tables:
                        atlas.write(painted.translate(table))


def build_sharing():
    # Keep the original control atlas and offsets stable. Match sharing_tiles in icons.lua.
    names = ("transfers", "link", "server", "send-media", "receive-media", "jams", "watch-together", "drive")
    bake(OUTPUT.with_name("sharing-icons-v1.bgra"), (16, 24, 36, 56), names, names)


def main():
    bake(OUTPUT, TILE_SIZES, ICONS, TINTED)
    build_sharing()


if __name__ == "__main__":
    main()
