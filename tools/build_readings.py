"""Build the read-only Japanese search index from a local Mozc dictionary_oss."""
from pathlib import Path
import re
import sys

REV = "2b9916deb8204f121a91e6ddad7bf88f0567d706"
SOURCE = f"https://github.com/google/mozc/tree/{REV}/src/data/dictionary_oss"
ASSETS = Path(__file__).resolve().parents[1] / "kairo-modules/system/assets"
KANJI = re.compile("[一-鿿々]")
VALID = re.compile("[一-鿿々ぁ-ゖァ-ヶー]{1,12}")
READING = re.compile("[ぁ-ゖー]+")
# Common music names where a general-purpose dictionary can pick another reading.
NAMES = {"椎名": "しいな", "林檎": "りんご", "唄": "うた", "東京事変": "とうきょうじへん",
         "宇多田": "うただ", "米津": "よねづ", "玄師": "けんし", "藤井": "ふじい",
         "真夜中": "まよなか", "初音": "はつね", "大森": "おおもり", "紅蓮華": "ぐれんげ", "風": "かぜ", "藤井風": "ふじいかぜ"}


def build(src):
    words = {}
    for i in range(10):
        with (src / f"dictionary{i:02}.txt").open(encoding="utf-8") as rows:
            for line in rows:
                kana, _, _, cost, word, *_ = line.rstrip("\n").split("\t")
                if not KANJI.search(word) or not VALID.fullmatch(word) or not READING.fullmatch(kana):
                    continue
                score = int(cost)
                # Collapse inflected endings, keeping the shared stem once.
                while len(word)>1 and len(kana)>1 and word[-1]==kana[-1]:
                    word, kana = word[:-1], kana[:-1]
                if len(word)>1 and score>6800:
                    continue
                if score < words.get(word, (100000,))[0]:
                    words[word] = score, kana
    words.update({word: (0, kana) for word, kana in NAMES.items()})
    # Group suffixes by first character for lazy loading. No database dependency.
    with (ASSETS / "readings.dat").open("wb") as out:
        prefix = ""
        for word, (_, kana) in sorted(words.items()):
            if prefix != word[0]:
                prefix = word[0]
                out.write(("\n" + prefix).encode())
            out.write((" " + word[1:] + ":" + kana).encode())
        out.write(b"\n")
    (ASSETS / "readings-license.txt").write_bytes(
        f"Reading data adapted from Mozc dictionary_oss\n{SOURCE}\n\n".encode()
        + (src / "README.txt").read_bytes().rstrip() + b"\n")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
