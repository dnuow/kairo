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
            path = bank / f"{hue}-{dark}-100.bgra"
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
    if hashlib.sha256(data).hexdigest() != "cd02954c25831492d79a6c0760122c8c579e68d68da34f5179ee68ffb2fd4fc6":
        raise ValueError("The artwork does not match the original Universal set")
    (ASSETS / "utility-icons-v1.bgra").write_bytes(data)
