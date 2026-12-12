from pathlib import Path
from statistics import median
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import build_utility_icons as icons


class ControlPaint(unittest.TestCase):
    def test_reload_uses_filter_face_in_every_accent(self):
        bank = icons.OUTPUT.read_bytes()
        offset = 0
        for size in icons.TILE_SIZES:
            frame = size * size * 4
            for hue in range(12):
                for dark in range(2):
                    def tile(name):
                        slot = hue * len(icons.TINTED) + icons.TINTED.index(name)
                        start = offset + (slot * 12 + dark * 6 + 5) * frame
                        return bank[start:start + frame]

                    funnel = tile('filter')
                    center = 4 * ((size // 3) * size + size // 2)
                    ring = tile('refresh')
                    for channel in range(3):
                        target = funnel[center + channel] / funnel[center + 3]
                        actual = median(ring[i + channel] / ring[i + 3]
                                        for i in range(0, frame, 4) if ring[i + 3] >= 185)
                        self.assertLess(abs(actual - target) * 255, 4, (size, hue, dark))
            offset += frame * 12 * (12 * len(icons.TINTED) + len(icons.ICONS))
        self.assertEqual(offset, len(bank))
