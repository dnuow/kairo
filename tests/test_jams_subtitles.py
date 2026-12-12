"""Exercise both Watch Together subtitle roles in real native players."""
from contextlib import contextmanager
import copy
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from test_jams import MPV, api, wait_until
from test_jams_web import FFMPEG, read_json
import test_jams_web as web
from tools.kairo_jam_relay import RequestError, checked_subtitles


def marker(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value) if isinstance(value, (dict, list)) else str(value), encoding="utf-8")
    temporary.replace(path)


class SubtitleProtocol(unittest.TestCase):
    def test_two_roles_are_bounded_and_discard_unshared_fields(self):
        payload = {"epoch": "3", "primary": {"id": 1, "title": "English", "lang": "en",
                   "cues": [{"start": 1000, "end": 9000, "text": "Hello & <world>"}],
                   "path": "/private/subtitle.srt"},
                   "secondary": {"id": 2, "title": "日本語", "lang": "ja", "cues": []}}
        result = checked_subtitles(payload)
        self.assertEqual(result["primary"]["cues"], payload["primary"]["cues"])
        self.assertEqual(result["secondary"]["id"], 2)
        self.assertNotIn("path", result["primary"])
        for invalid in (
                {"id": 0}, {"id": True}, {"id": 1_000_001},
                {"title": "https://private.invalid/subtitle"},
                {"cues": [{"start": 1, "end": 1, "text": "empty"}]},
                {"cues": [{"start": 0, "end": 1, "text": "あ" * 683}]},
                {"cues": [{"start": 0, "end": 1, "text": "x" * 2048}] * 4},
                {"cues": [{"start": 0, "end": 1, "text": "x"}] * 25}):
            with self.subTest(invalid=next(iter(invalid))):
                malformed = copy.deepcopy(payload)
                malformed["primary"].update(invalid)
                with self.assertRaises(RequestError):
                    checked_subtitles(malformed)


@unittest.skipUnless(MPV and FFMPEG and shutil.which("curl"), "mpv, FFmpeg and curl required")
class NativeSubtitles(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture = tempfile.TemporaryDirectory(prefix="kairo-subtitle-media-")
        cls.media = Path(cls.fixture.name)
        primary, secondary = cls.media / "first.srt", cls.media / "second.ass"
        cls.external = cls.media / "external.srt"
        def srt(prefix):
            return "\n\n".join(f"{index}\n{start} --> {end}\n{prefix} {word}"
                for index, (start, end, word) in enumerate((
                    ("00:00:00,000", "00:00:30,000", "opening & <literal>"),
                    ("00:00:30,000", "00:01:00,000", "middle"),
                    ("00:01:00,000", "00:02:00,000", "ending")), 1)) + "\n"
        primary.write_text(srt("Primary"), encoding="utf-8")
        cls.external.write_text(srt("External"), encoding="utf-8")
        secondary.write_text("""[Script Info]
ScriptType: v4.00+
PlayResX: 320
PlayResY: 180
[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,sans-serif,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,8,10,10,10,1
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 1,0:00:00.00,0:00:30.00,Default,,0,0,0,,{\\an7\\pos(48,25)}Shop sign
Dialogue: 2,0:00:00.00,0:00:30.00,Default,,0,0,0,,{\\an9\\move(290,50,180,80)\\frz12\\clip(95,15,310,140)}Moving sign
Dialogue: 0,0:00:00.00,0:00:30.00,Default,,0,0,0,,{\\i1}Secondary opening 日本語{\\i0}
Dialogue: 0,0:00:30.00,0:01:00.00,Default,,0,0,0,,Secondary middle 日本語
Dialogue: 0,0:01:00.00,0:02:00.00,Default,,0,0,0,,Secondary ending 日本語
""", encoding="utf-8")
        # A long drawing later in the episode must not flatten earlier signs.
        with secondary.open("a", encoding="utf-8") as stream:
            stream.write(r"Dialogue: 0,0:01:55.00,0:01:56.00,Default,,0,0,0,,{\p1}m 0 0 l "
                         + "1 1 2 2 " * 12000 + "\n")
        cls.clip = cls.media / "subtitles.mkv"
        subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=24",
                        "-f", "lavfi", "-i", "sine=frequency=440", "-i", str(primary), "-i", str(secondary),
                        "-map", "0:v", "-map", "1:a", "-map", "2:s", "-map", "3:s", "-t", "120",
                        "-threads", "2", "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac",
                        "-c:s", "copy", "-metadata:s:s:0", "title=English", "-metadata:s:s:0", "language=eng",
                        "-metadata:s:s:1", "title=Japanese", "-metadata:s:s:1", "language=jpn", str(cls.clip)],
                       check=True, timeout=45)

    @classmethod
    def tearDownClass(cls):
        cls.fixture.cleanup()

    @contextmanager
    def sharing(self, root, properties=None):
        setup = {"url": str(self.clip), "title": "Subtitle fixture",
                 "subtitles": [{"path": str(self.external), "title": "External English", "lang": "en"}],
                 "properties": {"sid": 1, "secondary-sid": 2}}
        setup["properties"].update(properties or {})
        with patch.dict(os.environ, {"JAM_SUBTITLE_PROBE": "1", "JAM_WATCH_PROBE": "1"}):
            with web.WebWatch.sharing(self, root, str(self.clip), setup) as value:
                yield value

    def subtitles(self, guest, primary, secondary, timeout=15):
        def ready():
            state = read_json(guest / "subtitle-state-1")
            if not state:
                return None
            for key, expected in (("sub-text", primary), ("secondary-sub-text", secondary)):
                if expected is None:
                    if state.get(key):
                        return None
                elif expected not in (state.get(key) or ""):
                    return None
            return state
        return wait_until(ready, f"native subtitle roles: {primary!r}, {secondary!r}", timeout)

    def test_host_caption_does_not_duplicate_guest_text(self):
        with tempfile.TemporaryDirectory(prefix="kairo-render-") as tmp, patch.dict(os.environ, {"JAM_RENDER_ASS": "1"}):
            with self.sharing(Path(tmp), {"sid": 2, "secondary-sid": "no"}) as (host, guest, url, _):
                state = api(url + "/state")
                self.assertNotIn("primary", state.get("subtitles") or {})
                marker(host / "select-tracks", {"sid": 1})
                self.subtitles(guest, "Primary opening", None)

    def test_sign_layout_preserves_position_and_simultaneous_dialogue(self):
        with tempfile.TemporaryDirectory(prefix="kairo-ass-") as tmp:
            with self.sharing(Path(tmp), {"sid": 2, "secondary-sid": "no"}) as (host, guest, url, _):
                wait_until(lambda: api(url + "/state").get("layouts", {}).get("primary") == 2, "ASS available", 15)
                def positioned():
                    probe = read_json(guest / "subtitle-state-1") or {}
                    text = probe.get("sub-text/ass", "")
                    return all(tag in text for tag in ("Secondary opening", r"\pos(48,25)",
                        r"\an9", r"\move(290,50,180,80)", r"\frz12", r"\clip(95,15,310,140)"))
                wait_until(positioned, "native ASS sign position with dialogue", 10)
                marker(host / "select-tracks", {"sid": 1})
                self.subtitles(guest, "Primary opening", None)
                self.assertNotIn("layouts", api(url + "/state"))

    def test_both_embedded_roles_and_external_switch_keep_independent_settings(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-subtitles-") as tmp:
            with self.sharing(Path(tmp)) as (host, guest, url, _):
                self.subtitles(guest, "Primary opening", "Secondary opening 日本語")
                state = api(url + "/state")
                self.assertEqual(state["subtitles"]["primary"]["id"], 1)
                self.assertEqual(state["subtitles"]["secondary"]["id"], 2)
                self.assertNotIn(str(self.media), json.dumps(state))
                self.assertEqual([track["id"] for track in state["watch"]["subtitle_tracks"]], [1, 2, 3])
                marker(guest / "child-command", ["set", "secondary-sid", "no"])
                wait_until(lambda: not (guest / "child-command").exists(), "native host-only subtitle attempt")
                self.subtitles(guest, "Primary opening", "Secondary opening 日本語")
                self.assertEqual(api(url + "/state")["watch"]["secondary_sid"], 2)
                marker(host / "select-tracks", {"sid": "no"})
                probe = self.subtitles(guest, None, "Secondary opening 日本語")
                self.assertNotEqual(probe.get("secondary-sid"), "no")
                marker(host / "select-tracks", {"sid": 3, "sub-delay": 1.25, "secondary-sub-delay": -0.5,
                                              "sub-pos": 83, "secondary-sub-pos": 12,
                                              "secondary-sub-visibility": False})
                probe = self.subtitles(guest, "External opening", "Secondary opening 日本語")
                def settings_applied():
                    value = read_json(guest / "subtitle-state-1") or {}
                    clock = api(url + "/state")["clock"]
                    shift = (clock["offset"] - clock["source_start"] - 500) / 1000 - value.get("demuxer-start-time", 0)
                    return value if (value.get("sub-delay") == 0 and abs(value.get("secondary-sub-delay", 0) - shift) < .002
                                     and value.get("sub-pos") == 83 and value.get("secondary-sub-pos") == 12
                                     and value.get("secondary-sub-visibility") is False) else None
                probe = wait_until(settings_applied, "independent native subtitle timing and placement")
                self.assertTrue(probe["sub-visibility"])
                state = api(url + "/state")
                self.assertEqual(state["watch"]["sub_delay"], 1250)
                self.assertEqual(state["watch"]["secondary_sub_delay"], -500)
                marker(guest / "child-command", ["add", "secondary-sub-delay", "-0.25"])
                wait_until(lambda: not (guest / "child-command").exists(), "guest subtitle edit handled")
                self.assertEqual(api(url + "/state")["watch"]["secondary_sub_delay"], -500)
                marker(host / "select-tracks", {"secondary-sid": "no"})
                self.subtitles(guest, "External opening", None)
                (host / "pause").touch()
                wait_until(lambda: api(url + "/state")["status"] == "paused", "host paused subtitles")
                marker(host / "select-tracks", {"sid": 1, "secondary-sid": 2, "sub-delay": 0,
                                              "secondary-sub-delay": 0, "secondary-sub-visibility": True})
                probe = self.subtitles(guest, "Primary opening", "Secondary opening 日本語")
                self.assertTrue(probe["pause"], "Subtitle selection should update while the picture is paused")
                self.assertFalse((guest / "listener-2.log").exists(), "Subtitle changes must keep the Watch player")

    def test_both_roles_follow_source_time_after_forward_and_backward_seek(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-subtitle-seek-") as tmp:
            with self.sharing(Path(tmp)) as (host, guest, url, _):
                self.subtitles(guest, "Primary opening", "Secondary opening 日本語")
                for target, word in ((35, "middle"), (8, "opening")):
                    old_epoch = api(url + "/state")["epoch"]
                    marker(host / "seek-to", target)
                    def loaded():
                        state = api(url + "/state")
                        probe = read_json(guest / "subtitle-state-1") or {}
                        if (state["epoch"] != old_epoch and f"/audio/{state['epoch']}/" in probe.get("path", "")
                                and "Primary " + word in probe.get("sub-text", "")
                                and "Secondary " + word in probe.get("secondary-sub-text", "")):
                            return state, probe
                    state, probe = wait_until(loaded, "both subtitle roles in the loaded seek epoch", 25)
                    self.assertEqual(probe["sub-text"].count("Primary " + word), 1)
                    self.assertEqual(probe["secondary-sub-text"].count("Secondary " + word), 1)
                    self.assertEqual(state["watch"]["sid"], 1)
                    self.assertEqual(state["watch"]["secondary_sid"], 2)
                    source_position = (state["clock"]["source_start"] - state["clock"]["offset"]) / 1000
                    source_position += probe["time-pos"] + probe["demuxer-start-time"]
                    self.assertGreater(source_position, target - 1)
                    self.assertLess(source_position, target + 12)
                self.assertFalse((guest / "listener-2.log").exists(), "Seeking must keep the Watch player")

    def test_positive_delay_keeps_a_cue_spanning_the_seek_visible_immediately(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-subtitle-delay-") as tmp:
            with self.sharing(Path(tmp), {"sub-delay": 5, "secondary-sub-delay": 3}) as (host, guest, url, _):
                old_epoch = api(url + "/state")["epoch"]
                marker(host / "seek-to", 35)
                def loaded():
                    state = api(url + "/state")
                    probe = read_json(guest / "subtitle-state-1") or {}
                    cues = state.get("subtitles", {}).get("primary", {}).get("cues", [])
                    if (state["epoch"] != old_epoch and f"/audio/{state['epoch']}/" in probe.get("path", "")
                            and (probe.get("time-pos") or 0) > 0.1
                            and any("Primary middle" in cue["text"] for cue in cues)):
                        return state, probe
                state, probe = wait_until(loaded, "delayed source cue and matching loaded guest epoch", 20)
                self.assertLess(probe["time-pos"], 2, "The check must happen before a spurious delay can elapse")
                self.assertEqual(state["watch"]["sub_delay"], 5000)
                self.assertEqual(state["watch"]["secondary_sub_delay"], 3000)
                self.subtitles(guest, "Primary middle", "Secondary middle", 1)
