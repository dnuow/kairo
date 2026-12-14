"""Extract the original 128px Universal glyphs without resizing or recoloring."""
from pathlib import Path
import argparse
import hashlib

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "kairo-modules/system/assets"
TILES = (9, 10, 13, 24)  # help, exit, close, guide
STRIDE = 128 * 128 * 4


def extract(bank):
    for hue in range(13):
        for dark in range(2):
            for opacity in range(50, 101, 10):
                path = bank / f"{hue}-{dark}-{opacity}.bgra"
                data = path.read_bytes()
                if len(data) != 27 * STRIDE:
                    raise ValueError(f"Invalid Universal atlas: {path}")
                for tile in TILES:
                    yield data[tile * STRIDE:(tile + 1) * STRIDE]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bank", type=Path, help="Original navigation assets/icons/Universal")
    args = parser.parse_args()
    data = b"".join(extract(args.bank))
    if hashlib.sha256(data).hexdigest() != "727dfe2daf56728547a5dd99d8e1f47d6358b17153b99477255a6b10701b3753":
        raise ValueError("The artwork does not match the original Universal set")
    (ASSETS / "utility-icons-v1.bgra").write_bytes(data)
