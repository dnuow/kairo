"""Keep native and Worker watch-state and guest-control validation equivalent."""
from copy import deepcopy
import json
from pathlib import Path
import shutil
import subprocess
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from tools.kairo_jam_relay import MAX_TRACK_TIME_MS, Relay, RequestError, checked_state, checked_subtitles, checked_watch


ROOT = Path(__file__).resolve().parents[1]
NODE = shutil.which("node")
WATCH = {
    "speed": 1000, "aid": 1, "sid": 3, "secondary_sid": 4,
    "sub_delay": 0, "secondary_sub_delay": 0, "sub_pos": 100, "secondary_sub_pos": 0,
    "sub_visibility": True, "secondary_sub_visibility": True,
    "audio_tracks": [{"id": 1, "title": "Original", "lang": "en", "codec": "aac"},
                     {"id": 2, "title": "Alternate", "lang": "ja", "codec": "flac"}],
    "subtitle_tracks": [{"id": 3, "title": "English", "lang": "en", "codec": "subrip"},
                        {"id": 4, "title": "日本語", "lang": "ja", "codec": "ass"}],
}
SUBTITLES = {"epoch": "1", "primary": {"id": 3, "title": "English", "lang": "en",
             "cues": [{"start": 0, "end": 2000, "text": "First line\nSecond\tline"}]},
             "secondary": {"id": 4, "title": "日本語", "lang": "ja",
             "cues": [{"start": -1000, "end": 2000, "text": "字幕"}]}}
STATE = {"status": "playing", "epoch": "1", "revision": 1, "interactive": True,
         "playback_controls": True, "media_kind": "video", "watch": WATCH,
         "clock": {"source_start": 0, "offset": 10000}, "subtitles": SUBTITLES,
         "queue": [{"id": 1, "title": "Video", "place": "current"}, {"id": 2, "title": "Next", "place": "next"}],
         "track": {"id": 1, "title": "Video", "artist": "", "album": "", "position": 0,
                   "duration": 60000, "can_seek": True, "live": False}}


def changed(value, path, replacement):
    value = deepcopy(value)
    cursor = value
    for key in path[:-1]:
        cursor = cursor[key]
    cursor[path[-1]] = replacement
    return value


def validation_cases():
    cases = []
    def case(name, kind, data, status=200, current=None):
        cases.append({"name": name, "kind": kind, "data": deepcopy(data), "status": status, "current": deepcopy(current)})
    case("complete watch state", "watch", WATCH)
    for field, low, high in (("speed", 250, 4000), ("sub_delay", -300000, 300000),
                              ("secondary_sub_delay", -300000, 300000), ("sub_pos", 0, 150), ("secondary_sub_pos", 0, 150)):
        for value in (low, high):
            case(field + " boundary " + str(value), "watch", {field: value}, current=WATCH)
        for value in (low - 1, high + 1, True, 1.5, "1000", None):
            case(field + " invalid " + repr(value), "watch", {field: value}, 400, WATCH)
    for field in ("sub_visibility", "secondary_sub_visibility"):
        for value in (True, False):
            case(field + str(value), "watch", {field: value}, current=WATCH)
        for value in (0, 1, "yes", None):
            case(field + " invalid " + repr(value), "watch", {field: value}, 400, WATCH)
    for name, settings in (("alternate audio", {"aid": 2}), ("disabled audio", {"aid": 0}),
                           ("swap primary and secondary", {"sid": 4, "secondary_sid": 3}),
                           ("disable both subtitles", {"sid": 0, "secondary_sid": 0})):
        case(name, "watch", settings, current=WATCH)
    for settings in ({"aid": 999}, {"sid": 999}, {"secondary_sid": 999}, {"sid": 4}, {"secondary_sid": 3},
                     {"audio_tracks": []}, {"subtitle_tracks": []}, {"vf": "arbitrary"}, {"sub-add": "file:///private"}, {}, None, []):
        case("rejected setting " + repr(settings), "watch", settings, 400, WATCH)
    empty = {**WATCH, "aid": 0, "sid": 0, "secondary_sid": 0, "audio_tracks": {}, "subtitle_tracks": {}}
    case("empty Lua catalogs", "watch", empty)
    for field in ("audio_tracks", "subtitle_tracks"):
        for value in (None, False, "tracks", [{"id": 1}] * 65, [0], [None], []):
            case(field + " invalid catalog " + repr(value)[:50], "watch", changed(WATCH, [field], value), 400)
        for value in (0, 1000001, -1, True, None, "1", 1.5):
            case(field + " invalid id " + repr(value), "watch", changed(WATCH, [field, 0, "id"], value), 400)
        duplicate = deepcopy(WATCH)
        duplicate[field][1]["id"] = duplicate[field][0]["id"]
        case(field + " duplicate ids", "watch", duplicate, 400)
        for name, limit in (("title", 160), ("lang", 32), ("codec", 32)):
            case(field + " Unicode length boundary " + name, "watch", changed(WATCH, [field, 0, name], "😀" * limit))
            for value in (None, 1, "x" * (limit + 1), "unsafe\ntext", "bad\x7f"):
                case(field + " invalid " + name + " " + repr(value)[:30], "watch", changed(WATCH, [field, 0, name], value), 400)
    case("unknown state property", "watch", {**WATCH, "unsafe_path": "file:///private"}, 400)
    incomplete = deepcopy(WATCH)
    incomplete.pop("secondary_sub_visibility")
    case("missing required state property", "watch", incomplete, 400)
    case("subtitle state", "subtitles", SUBTITLES)
    case("empty subtitle Lua cues", "subtitles", changed(SUBTITLES, ["primary", "cues"], {}))
    case("empty subtitle declaration", "subtitles", {"epoch": "1"})
    for field, value in (("epoch", "0"), ("epoch", "01"), ("epoch", "1000000000"), ("epoch", 1)):
        case("invalid subtitle epoch " + repr(value), "subtitles", changed(SUBTITLES, [field], value), 400)
    for field, value in (("id", True), ("id", 0), ("id", 1000001), ("title", None), ("lang", None), ("cues", None),
                         ("title", "https://private.example/track?token=secret"), ("title", "😀" * 161),
                         ("title", "unsafe\nlabel"), ("lang", "bad language"), ("lang", "en" * 17)):
        case("invalid subtitle " + field + " " + repr(value)[:35], "subtitles", changed(SUBTITLES, ["primary", field], value), 400)
    for field, value in (("start", -300001), ("start", True), ("end", 0), ("end", MAX_TRACK_TIME_MS + 300001),
                         ("text", "x" * 2049), ("text", "界" * 683), ("text", "bad\rline"), ("text", None)):
        case("invalid cue " + field + " " + repr(value)[:30], "subtitles", changed(SUBTITLES, ["primary", "cues", 0, field], value), 400)
    for count, size, expected in ((24, 1, 200), (25, 1, 400), (3, 2048, 200), (4, 2048, 400)):
        cues = [{"start": i * 1000, "end": i * 1000 + 1000, "text": "x" * size} for i in range(count)]
        case("cue count and byte budget " + str((count, size)), "subtitles", changed(SUBTITLES, ["primary", "cues"], cues), expected)
    case("watch and subtitle hooks in published state", "state", STATE)
    case("invalid watch state rejected on publication", "state", changed(STATE, ["watch", "sid"], 999), 400)
    case("invalid subtitle rejected on publication", "state", changed(STATE, ["subtitles", "primary", "cues", 0, "end"], 0), 400)
    for value in (-1, 60001, True, "10000"):
        case("invalid source clock " + repr(value), "state", changed(STATE, ["clock", "offset"], value), 400)
    return cases


def command_cases():
    cases = []
    def case(name, settings, expected=202, state=None, command=None, pending=False):
        body = {"action": "settings", "id": 1, "revision": 1, "settings": settings}
        body.update(command or {})
        cases.append({"name": name, "state": deepcopy(state or STATE), "command": body, "pending": pending, "status": expected})
    for name, settings in (("speed", {"speed": 1250}), ("audio", {"aid": 2}),
                           ("dual subtitle swap", {"sid": 4, "secondary_sid": 3}),
                           ("subtitle offsets and positions", {"sub_delay": -300000, "secondary_sub_delay": 300000, "sub_pos": 0, "secondary_sub_pos": 150}),
                           ("subtitle visibility", {"sub_visibility": False, "secondary_sub_visibility": False})):
        case(name, settings)
    case("paused settings", {"speed": 500}, state={**STATE, "status": "paused", "epoch": ""})
    case("buffering settings", {"speed": 1500}, state={**STATE, "status": "buffering", "epoch": ""})
    case("permission disabled", {"speed": 1250}, 403, {**STATE, "interactive": False})
    case("controls disabled", {"speed": 1250}, 409, {**STATE, "playback_controls": False})
    case("audio room", {"speed": 1250}, 409, {**STATE, "media_kind": "audio"})
    no_watch = deepcopy(STATE)
    no_watch.pop("watch")
    case("missing watch capability", {"speed": 1250}, 409, no_watch)
    for status in ("waiting", "unsupported"):
        case(status + " room", {"speed": 1250}, 409, {**STATE, "status": status, "epoch": ""})
    case("stale revision", {"speed": 1250}, 409, command={"revision": 0})
    case("future revision", {"speed": 1250}, 409, command={"revision": 2})
    case("wrong current track", {"speed": 1250}, 409, command={"id": 2})
    case("pending command", {"speed": 1250}, 409, pending=True)
    for settings in ({"speed": True}, {"sid": 999}, {"sid": 4}, {"secondary_sid": 3},
                     {"sub_delay": 300001}, {"audio_tracks": []}, {"vf": "arbitrary"},
                     {"sub-add": "http://private.example/track"}, {"speed": 1250, "volume": 100}, {}, None):
        case("invalid settings " + repr(settings), settings, 400)
    return cases


def validation_result(case):
    try:
        function = {"watch": checked_watch, "state": checked_state, "subtitles": checked_subtitles}[case["kind"]]
        value = function(case["data"], case["current"]) if case["kind"] == "watch" else function(case["data"])
        return {"status": 200, "value": value}
    except RequestError as error:
        return {"status": error.status}


def api(url, body):
    request = Request(url, data=json.dumps(body, ensure_ascii=False).encode(), headers={"Content-Type": "application/json"})
    try:
        response = urlopen(request, timeout=5)
    except HTTPError as error:
        response = error
    with response:
        return response.code, json.load(response)


def native_commands(cases):
    results = []
    with Relay(("127.0.0.1", 0)) as relay:
        server = threading.Thread(target=relay.serve_forever, daemon=True)
        server.start()
        root = "http://127.0.0.1:%d/api/jams/" % relay.server_port
        try:
            for case in cases:
                _, room = api(root + "rooms", {})
                host = root + room["room"] + "/" + room["host"]
                guest = root + room["room"] + "/" + room["guest"]
                status, _ = api(host + "/state", case["state"])
                if status != 200:
                    raise AssertionError("Invalid command fixture: " + case["name"])
                if case["pending"]:
                    status, _ = api(guest + "/queue", {"action": "settings", "id": 1, "revision": 1, "settings": {"speed": 1000}})
                    if status != 202:
                        raise AssertionError("Pending command fixture was rejected")
                status, _ = api(guest + "/queue", case["command"])
                _, response = api(host + "/state", case["state"])
                commands = response["commands"]
                _, acknowledged = api(host + "/state", {**case["state"], "ack": commands[0]["sequence"] if commands else 0})
                results.append({"status": status, "commands": commands, "acknowledged": acknowledged["commands"]})
                api(host + "/close", {})
        finally:
            relay.shutdown()
            server.join()
    return results


SCENARIO = r"""
import fs from 'node:fs';
import crypto from 'node:crypto';
if (!globalThis.crypto) globalThis.crypto = crypto.webcrypto;
const payload = JSON.parse(fs.readFileSync(0, 'utf8'));
const source = fs.readFileSync('tools/jams-worker/relay.mjs', 'utf8')
    .replace('import { DurableObject } from "cloudflare:workers";', 'class DurableObject {}')
    + '\nexport { checkedWatch, checkedState, checkedSubtitles };';
const { checkedWatch, checkedState, checkedSubtitles, JamsRelay } = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
const validations = payload.validations.map(item => {
    try {
        const value = item.kind === 'watch' ? checkedWatch(item.data, item.current)
            : item.kind === 'state' ? checkedState(item.data) : checkedSubtitles(item.data);
        return { status: 200, value };
    } catch (error) { return { status: error.status || 500 }; }
});
const commands = [];
for (const item of payload.commands) {
    const relay = new JamsRelay();
    const root = 'https://relay.invalid/api/jams/';
    const api = (url, body) => relay.fetch(new Request(url, { method: 'POST', body: JSON.stringify(body) }));
    const room = await (await api(root + 'rooms', {})).json();
    const host = root + room.room + '/' + room.host, guest = root + room.room + '/' + room.guest;
    if ((await api(host + '/state', item.state)).status !== 200) throw new Error('Invalid state fixture: ' + item.name);
    if (item.pending) {
        const first = await api(guest + '/queue', { action: 'settings', id: 1, revision: 1, settings: { speed: 1000 } });
        if (first.status !== 202) throw new Error('Pending command fixture failed');
    }
    const status = (await api(guest + '/queue', item.command)).status;
    const response = await (await api(host + '/state', item.state)).json();
    const acknowledged = await (await api(host + '/state', { ...item.state, ack: response.commands[0]?.sequence || 0 })).json();
    commands.push({ status, commands: response.commands, acknowledged: acknowledged.commands });
}
console.log(JSON.stringify({ validations, commands }));
"""


class WatchControls(unittest.TestCase):
    def test_native_watch_catalog_types_bounds_and_subtitle_hooks(self):
        for case in validation_cases():
            with self.subTest(case=case["name"]):
                result = validation_result(case)
                self.assertEqual(result["status"], case["status"])
        published = checked_state(deepcopy(STATE))
        self.assertEqual(published["watch"], WATCH)
        self.assertEqual(published["subtitles"], SUBTITLES)
        self.assertEqual(published["clock"], STATE["clock"])

    def test_native_settings_permissions_revision_track_and_acknowledgment(self):
        cases = command_cases()
        for case, result in zip(cases, native_commands(cases)):
            with self.subTest(case=case["name"]):
                self.assertEqual(result["status"], case["status"])
                self.assertEqual(result["acknowledged"], [])
                if case["status"] == 202:
                    self.assertEqual(result["commands"], [{"sequence": 1, "revision": 1, "id": 1,
                                                          "action": "settings", "settings": case["command"]["settings"]}])
                elif not case["pending"]:
                    self.assertEqual(result["commands"], [])

    @unittest.skipUnless(NODE, "Node is required for Worker watch-control parity")
    def test_worker_and_native_watch_validation_and_commands_match(self):
        validations, commands = validation_cases(), command_cases()
        source = "const fixture = " + json.dumps({"validations": validations, "commands": commands}, ensure_ascii=False) + ";\n"
        scenario = SCENARIO.replace("const payload = JSON.parse(fs.readFileSync(0, 'utf8'));", "const payload = fixture;")
        result = subprocess.run([NODE, "--input-type=module"], input=source + scenario, encoding="utf-8",
                                cwd=ROOT, text=True, capture_output=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr[-4000:])
        worker = json.loads(result.stdout)
        self.assertEqual(len(worker["validations"]), len(validations))
        for case, actual in zip(validations, worker["validations"]):
            with self.subTest(case=case["name"]):
                self.assertEqual(actual["status"], case["status"])
                self.assertEqual(actual, validation_result(case))
        for case, actual, expected in zip(commands, worker["commands"], native_commands(commands)):
            with self.subTest(command=case["name"]):
                self.assertEqual(actual, expected)


if __name__ == "__main__":
    unittest.main()
