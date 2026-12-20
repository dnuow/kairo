#!/usr/bin/env python3
"""In-memory HTTP relay for private KAIRO Jams. Bind behind an HTTPS proxy."""
import argparse
from dataclasses import dataclass, field
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import gzip
import hmac
import json
import math
import re
import secrets
import threading
import time
from urllib.parse import unquote, urlsplit

BASE = "/api/jams"
LEASE = 45
# Count a listener across two missed 5 s polls plus reconnect jitter.
# Watch feedback ages independently so stale samples never guide the encoder.
GUEST_LEASE = 18
FEEDBACK_LEASE = 4
MAX_GUESTS = 64
PLAYBACK_ACTIONS = ("play", "pause", "previous", "next", "seek")
PEER_ROOM = "local-jam-session"
MAX_ROOMS = 12
MAX_QUEUE = 120
MAX_ASS = 4 * 1024 * 1024
MAX_SEGMENT = 96 * 1024
MAX_VIDEO_SEGMENT = 8 * 1024 * 1024
MAX_VIDEO_BUFFER = 32 * 1024 * 1024
MAX_MEDIA_BUFFER = 64 * 1024 * 1024
MAX_VIDEO_ROOMS = 2
COVER_BYTES = 144 * 144 * 4
MAX_MUSIC_COPY_BYTES = 64 * 1024 * 1024
MAX_OFFERS = 16


def shared_audio_type(data):
    if len(data) >= 32:
        if data.startswith(b"\x1aE\xdf\xa3"):
            return "audio/x-matroska"
        if data[4:8] == b"ftyp":
            return "audio/mp4"
    return None


MAX_TRACK_TIME_MS = 7 * 24 * 60 * 60 * 1_000
PLAYLIST = "live.m3u8"
PCM_SEGMENT = re.compile(r"p([0-9]{8})-(s16le|s32le|f32le)-([1-9][0-9]{3,4})-([12])\.pcm")
MAX_PCM = 96000 * 2 * 4  # one second at the highest supported stereo rate
SEGMENT = re.compile(r"s[0-9]{8}\.ts")
EPOCH = re.compile(r"[1-9][0-9]{0,8}")
TOKEN = re.compile(r"[a-zA-Z0-9_-]{16,64}")
STATES = {"waiting", "buffering", "playing", "paused", "unsupported"}
PRIVATE_QUERY = {"token", "access_token", "auth", "authorization", "password",
                 "signature", "sig", "policy", "key", "api_key", "jwt", "session",
                 "expires", "hdnts", "hdnea"}


def checked_direct_url(value):
    if not isinstance(value, str) or len(value.encode("utf-8")) > 2048 or not re.fullmatch(
            r"https://[A-Za-z0-9.-]+(?:[/?][^\s\\#\x00-\x1f\x7f]*)?", value):
        raise RequestError(400)
    url = urlsplit(value)
    domain = url.hostname
    if not domain or len(domain) > 253 or not re.fullmatch(
            r"(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]", domain):
        raise RequestError(400)
    if domain.rsplit(".", 1)[1] in {"localhost", "local", "internal", "lan", "home"} or domain.endswith(".home.arpa"):
        raise RequestError(400)
    for pair in re.split(r"[&;]", url.query):
        key = unquote(pair.split("=", 1)[0]).lower()
        if key in PRIVATE_QUERY or key.startswith(("x-amz-", "x-goog-")):
            raise RequestError(400)
    return value


@dataclass
class Room:
    host: str = field(default_factory=lambda: secrets.token_urlsafe(32))
    guest: str = field(default_factory=lambda: secrets.token_urlsafe(24))
    touched: float = field(default_factory=time.monotonic)
    state: dict = field(default_factory=lambda: {
        "status": "waiting", "epoch": "", "revision": 0, "interactive": False, "queue": []
    })
    commands: list = field(default_factory=list)
    guests: dict = field(default_factory=dict)
    feedback: dict = field(default_factory=dict)
    sequence: int = 0
    audio_epoch: str = ""
    segments: dict = field(default_factory=dict)
    playlist: bytes = b""
    latest_segment: float = 0
    pcm: dict = field(default_factory=dict)
    pcm_format: tuple = ()
    latest_pcm: float = 0
    layouts: dict = field(default_factory=dict)
    cover: bytes = b""
    uploads: int = 0
    uploading: bool = False
    offer: tuple | None = None
    tracks: dict = field(default_factory=dict)

    def clear_audio(self, epoch=""):
        self.audio_epoch = epoch
        self.segments.clear()
        self.playlist = b""
        self.latest_segment = 0
        self.pcm.clear()
        self.pcm_format = ()
        self.latest_pcm = 0

    def guest_count(self, now, listener=None):
        for key in [key for key, seen in self.guests.items() if now - seen >= GUEST_LEASE]:
            del self.guests[key]
        # A state poll renews presence, never a previous playback report.
        for key, sample in list(self.feedback.items()):
            if key not in self.guests or now - sample['seen'] >= FEEDBACK_LEASE:
                del self.feedback[key]
        if listener and TOKEN.fullmatch(listener) and (listener in self.guests or len(self.guests) < MAX_GUESTS):
            self.guests[listener] = now
        return len(self.guests)

    def watch_feedback(self, now):
        self.guest_count(now)
        rows = [value for value in self.feedback.values()
                if value['epoch'] == self.state['epoch']
                and value['track_id'] == self.track_id()]
        rates = [row['delivery_kbps'] for row in rows if 'delivery_kbps' in row and not row.get('original')]
        return {'epoch': self.state['epoch'], 'track_id': self.track_id() or 0,
                **({'delivery_kbps': min(rates)} if rates else {}),
                **({'original_only': True} if rows and len(rows) == len(self.guests)
                   and all(row.get('original') for row in rows) else {}),
                'count': len(rows), 'ready': sum(row['ready'] for row in rows),
                'min_buffer_ms': min((row['buffer_ms'] for row in rows), default=0),
                'min_position': min((row['position'] for row in rows), default=0),
                'max_position': max((row['position'] for row in rows), default=0),
                'starved': any(row['starved'] for row in rows)}

    def receive_feedback(self, data, listener, now):
        if not isinstance(listener, str) or not TOKEN.fullmatch(listener):
            raise RequestError(400)
        value = checked_feedback(data)
        if (self.state.get('media_kind') != 'video' or value['epoch'] != self.state['epoch']
                or value['track_id'] != self.track_id()):
            raise RequestError(409)
        self.guest_count(now, listener)
        if listener not in self.guests:
            raise RequestError(503)
        old = self.feedback.get(listener)
        if (old and old['epoch'] == value['epoch'] and old['track_id'] == value['track_id']
                and value['sequence'] <= old['sequence']):
            raise RequestError(409)
        self.feedback[listener] = {**value, 'seen': now}

    def track_id(self):
        return self.state.get("track", {}).get("id")

    def copy_ids(self):
        upcoming = next((row["id"] for row in self.state["queue"] if row["place"] == "next"), None)
        return {self.track_id(), upcoming} - {None}


class RequestError(Exception):
    def __init__(self, status):
        self.status = status


def integer(value, minimum, maximum):
    if type(value) is not int or not minimum <= value <= maximum:
        raise RequestError(400)
    return value


WATCH_NUMBERS = {"speed": (250, 4000), "aid": (0, 1000000), "sid": (0, 1000000),
                 "secondary_sid": (0, 1000000), "sub_delay": (-300000, 300000),
                 "secondary_sub_delay": (-300000, 300000), "sub_pos": (0, 150),
                 "secondary_sub_pos": (0, 150)}
WATCH_BOOLEANS = ("sub_visibility", "secondary_sub_visibility")
WATCH_TRACKS = {"aid": "audio_tracks", "sid": "subtitle_tracks", "secondary_sid": "subtitle_tracks"}


def checked_feedback(data):
    fields = {'epoch', 'track_id', 'sequence', 'ready', 'buffer_ms', 'position', 'starved'}
    original = isinstance(data, dict) and data.get('original') is True
    if original:
        fields.add('original')
    extra = {}
    if isinstance(data, dict) and 'delivery_kbps' in data:
        fields.add('delivery_kbps')
        extra['delivery_kbps'] = integer(data['delivery_kbps'], 1, 1000000)
    if (not isinstance(data, dict) or set(data) != fields
            or not isinstance(data['epoch'], str) or not EPOCH.fullmatch(data['epoch'])
            or type(data['ready']) is not bool or type(data['starved']) is not bool):
        raise RequestError(400)
    return {**extra, **({'original': True} if original else {}),
            'epoch': data['epoch'], 'track_id': integer(data['track_id'], 1, 2**53 - 1),
            'sequence': integer(data['sequence'], 1, 2**31 - 1), 'ready': data['ready'],
            'buffer_ms': integer(data['buffer_ms'], 0, 60000),
            'position': integer(data['position'], 0, MAX_TRACK_TIME_MS), 'starved': data['starved']}


def checked_quality(data):
    choices = {'profile': {'high', 'balanced', 'low', 'economy'},
               'mode': {'Auto', 'High', 'Balanced', 'Low', 'Economy'},
               'reason': {'initial', 'manual', 'network', 'encoding', 'buffering', 'recovery'}}
    fields = set(choices) | {'width', 'height', 'fps', 'video_kbps', 'audio_kbps'}
    if not isinstance(data, dict) or set(data) != fields:
        raise RequestError(400)
    result = {}
    for name, values in choices.items():
        if not isinstance(data[name], str) or data[name] not in values:
            raise RequestError(400)
        result[name] = data[name]
    for name, limit in (('width', 16384), ('height', 16384), ('video_kbps', 96000), ('audio_kbps', 1024)):
        result[name] = integer(data[name], 0, limit)
    fps = data['fps']
    if type(fps) not in (int, float) or not math.isfinite(fps) or not 0 <= fps <= 1000:
        raise RequestError(400)
    result['fps'] = fps
    return result


def checked_watch(data, current=None):
    if not isinstance(data, dict) or not data:
        raise RequestError(400)
    allowed = set(WATCH_NUMBERS) | set(WATCH_BOOLEANS)
    if current is None:
        allowed |= {"audio_tracks", "subtitle_tracks"}
        if set(data) != allowed:
            raise RequestError(400)
    elif not set(data).issubset(allowed):
        raise RequestError(400)
    result = {}
    for key, value in data.items():
        if key in WATCH_NUMBERS:
            result[key] = integer(value, *WATCH_NUMBERS[key])
        elif key in WATCH_BOOLEANS:
            if type(value) is not bool:
                raise RequestError(400)
            result[key] = value
        else:
            if value == {}:
                value = []
            if not isinstance(value, list) or len(value) > 64:
                raise RequestError(400)
            rows, ids = [], set()
            for track in value:
                if not isinstance(track, dict):
                    raise RequestError(400)
                identifier = integer(track.get("id"), 1, 1000000)
                if identifier in ids:
                    raise RequestError(400)
                ids.add(identifier)
                row = {"id": identifier}
                for name, limit in (("title", 160), ("lang", 32), ("codec", 32)):
                    text = track.get(name, "")
                    if not isinstance(text, str) or len(text) > limit or any(ord(c) < 32 or ord(c) == 127 for c in text):
                        raise RequestError(400)
                    row[name] = text
                rows.append(row)
            result[key] = rows
    merged = {**(current or {}), **result}
    for key, name in WATCH_TRACKS.items():
        if merged[key] and not any(row["id"] == merged[key] for row in merged[name]):
            raise RequestError(400)
    if merged["sid"] and merged["sid"] == merged["secondary_sid"]:
        raise RequestError(400)
    return result


def checked_state(data):
    status, epoch = data.get("status"), data.get("epoch", "")
    queue = data.get("queue", [])
    if queue == {}:
        queue = []  # mpv represents an empty Lua table as an object.
    if (not isinstance(status, str) or status not in STATES or not isinstance(epoch, str)
            or epoch and not EPOCH.fullmatch(epoch) or not isinstance(queue, list)
            or len(queue) > MAX_QUEUE or type(data.get("interactive")) is not bool):
        raise RequestError(400)
    rows, ids = [], set()
    for item in queue:
        if (not isinstance(item, dict) or not isinstance(item.get("title"), str)
                or item.get("place") not in ("past", "current", "next", "unavailable")):
            raise RequestError(400)
        key = integer(item.get("id"), 1, 2**53 - 1)
        if key in ids:
            raise RequestError(400)
        ids.add(key)
        rows.append({"id": key, "title": item["title"][:160], "place": item["place"]})
    state = {"status": status, "epoch": epoch, "revision": integer(data.get("revision"), 1, 2**31 - 1),
             "interactive": data["interactive"], "queue": rows}
    if data.get("playback_controls") is True:
        state["playback_controls"] = True
    if "direct_url" in data:
        state["direct_url"] = checked_direct_url(data["direct_url"])
    if data.get("media_kind") == "video":
        state["media_kind"] = "video"
        if data.get("guest_videos") is True:
            state["guest_videos"] = True
        if "watch" in data:
            state["watch"] = checked_watch(data["watch"])
        if "subtitles" in data:
            state["subtitles"] = checked_subtitles(data["subtitles"])
        if "clock" in data:
            clock = data["clock"]
            if not isinstance(clock, dict):
                raise RequestError(400)
            state["clock"] = {"source_start": integer(clock.get("source_start"), 0, MAX_TRACK_TIME_MS),
                              "offset": integer(clock.get("offset"), 0, 60000)}
            if any(key in clock for key in ('presentation_position', 'paused', 'version')):
                if type(clock.get('paused')) is not bool:
                    raise RequestError(400)
                state['clock'].update({
                    'presentation_position': integer(clock.get('presentation_position'), 0, MAX_TRACK_TIME_MS),
                    'paused': clock['paused'], 'version': integer(clock.get('version'), 1, 2**31 - 1)})
        if 'quality' in data:
            state['quality'] = checked_quality(data['quality'])
    if "media_kind" not in state and "audio_speed" in data:
        state["audio_speed"] = integer(data["audio_speed"], 250, 4000)
    offer = data.get("original_offer")
    if isinstance(offer, str) and re.fullmatch(r"KS1-[A-Za-z0-9_-]{66,96}", offer) and "media_kind" not in state:
        state["original_offer"] = offer
    track = data.get("track")
    if track is not None:
        if not isinstance(track, dict):
            raise RequestError(400)
        track_id = integer(track.get("id"), 1, 2**53 - 1)
        if not any(row["id"] == track_id and row["place"] == "current" for row in rows):
            raise RequestError(400)
        text = {}
        for key in ("title", "artist", "album"):
            value = track.get(key, "")
            if not isinstance(value, str):
                raise RequestError(400)
            text[key] = value[:160]
        state["track"] = {
            **text, "id": track_id,
            "position": integer(track.get("position"), 0, MAX_TRACK_TIME_MS),
            "duration": integer(track.get("duration"), 0, MAX_TRACK_TIME_MS),
        }
        for key in ("can_seek", "live"):
            if key in track:
                if type(track[key]) is not bool:
                    raise RequestError(400)
                state["track"][key] = track[key]
    return state


def checked_subtitles(data):
    if not isinstance(data, dict) or not isinstance(data.get("epoch"), str) or not EPOCH.fullmatch(data["epoch"]):
        raise RequestError(400)
    result = {"epoch": data["epoch"]}
    for role in ("primary", "secondary"):
        if role not in data:
            continue
        track = data[role]
        if not isinstance(track, dict):
            raise RequestError(400)
        identifier = integer(track.get("id"), 1, 1_000_000)
        title, lang = track.get("title", ""), track.get("lang", "")
        if (not isinstance(title, str) or len(title) > 160 or "://" in title
                or any(ord(char) < 32 or ord(char) == 127 for char in title)
                or not isinstance(lang, str) or len(lang) > 32 or lang and not re.fullmatch(r"[A-Za-z0-9_-]+", lang)):
            raise RequestError(400)
        cues = track.get("cues", [])
        if cues == {}:
            cues = []
        if not isinstance(cues, list) or len(cues) > 24:
            raise RequestError(400)
        rows, size = [], 0
        for cue in cues:
            if not isinstance(cue, dict) or not isinstance(cue.get("text"), str):
                raise RequestError(400)
            start = integer(cue.get("start"), -300_000, MAX_TRACK_TIME_MS + 300_000)
            end = integer(cue.get("end"), start + 1, MAX_TRACK_TIME_MS + 300_000)
            text = cue["text"]
            count = len(text.encode("utf-8"))
            if count > 2048 or any(ord(char) < 32 and char not in "\n\t" or ord(char) == 127 for char in text):
                raise RequestError(400)
            size += count
            if size > 6144:
                raise RequestError(400)
            rows.append({"start": start, "end": end, "text": text})
        result[role] = {"id": identifier, "title": title, "lang": lang, "cues": rows}
    return result


class Relay(ThreadingHTTPServer):
    daemon_threads = True
    # A fresh transfer can open the full data window and a heartbeat at once.
    request_queue_size = 16

    def __init__(self, address, guest_of=None):
        self.rooms = {} if guest_of is None else guest_of.rooms
        self.lock = threading.Lock() if guest_of is None else guest_of.lock
        self.audio_ready = guest_of.audio_ready if guest_of else threading.Condition(self.lock)
        self.live_slots = threading.BoundedSemaphore(8)
        self.guest_only = guest_of is not None
        self.peer_invite = None
        self.slots = threading.BoundedSemaphore(32)
        self.keep_alive_slots = threading.BoundedSemaphore(24)
        self.media_slots = guest_of.media_slots if guest_of is not None else threading.BoundedSemaphore(1)
        super().__init__(address, Handler)

    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            request.close()
            return
        try:
            super().process_request(request, address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, address):
        try:
            request.settimeout(5)
            super().process_request_thread(request, address)
        finally:
            self.slots.release()


class LiveMusic:
    """A single HTTP response carrying consecutive MPEG-TS or native PCM segments."""
    length = None  # close-delimited, one epoch only

    def __init__(self, server, key, room, epoch, pcm=False):
        self.pcm = pcm
        self.server, self.key, self.room, self.epoch = server, key, room, epoch

    def __iter__(self):
        server, room = self.server, self.room
        cursor = None
        while True:
            # Wait under the shared owner/guest condition. Never hold the
            # room lock while a socket is writing or retain an unsent queue.
            with server.audio_ready:
                if (server.rooms.get(self.key) is not room or room.audio_epoch != self.epoch
                        or room.state.get("media_kind") == "video"
                        or time.monotonic()-room.touched > LEASE
                        or time.monotonic()-(room.latest_pcm if self.pcm else room.latest_segment) > 8):
                    return
                segments = room.pcm if self.pcm else room.segments
                names = sorted(segments)
                if not names or (cursor is not None and names[-1] <= cursor):
                    server.audio_ready.wait(.75)
                    continue
                if cursor is None or not self.pcm and cursor < names[0]:
                    name = names[max(0, len(names)-2)]
                else:
                    name = next(n for n in names if n > cursor)
                if self.pcm and cursor is not None and name != cursor + 1:
                    return  # A stalled reader must reconnect, never splice over missing samples.
                data = segments[name]
                cursor = name
            yield data


class Handler(BaseHTTPRequestHandler):
    disable_nagle_algorithm = True
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        # Request paths contain room credentials.
        pass

    def track_response(self, data):
        content_type = shared_audio_type(data)
        size = len(data)
        self.response_headers = {"Accept-Ranges": "bytes"}
        value = self.headers.get("Range")
        if value is None:
            return 200, data, content_type
        match = re.fullmatch(r"bytes=([0-9]{0,10})-([0-9]{0,10})", value)
        if match and (match[1] or match[2]):
            if match[1]:
                start = int(match[1])
                end = min(int(match[2]), size - 1) if match[2] else size - 1
            else:
                start = max(0, size - int(match[2]))
                end = size - 1
            if 0 <= start <= end < size:
                self.response_headers["Content-Range"] = f"bytes {start}-{end}/{size}"
                return 206, memoryview(data)[start:end + 1], content_type
        self.response_headers["Content-Range"] = f"bytes */{size}"
        raise RequestError(416)

    def send_payload(self, status, data=b"", content_type="application/json"):
        try:
            self._send_payload(status, data, content_type)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            # A cancelled seek can disconnect during the headers or any chunk.
            self.close_connection = True

    def _send_payload(self, status, data, content_type):
        if isinstance(data, dict):
            data = json.dumps(data, ensure_ascii=True).encode("ascii")
        # Compress only negotiated subtitle responses, outside the room lock.
        # Avoid recompressing media and do not accept compressed uploads.
        if status == 200 and getattr(self, "compress_layout", False) and len(data) >= 4096:
            compressed = gzip.compress(data, compresslevel=1)
            if len(compressed) < len(data):
                data = compressed
                self.response_headers["Content-Encoding"] = "gzip"
        connection_tokens = {token.strip().lower() for value in self.headers.get_all("Connection", [])
                             for token in value.split(",")}
        stream = hasattr(data, "length")
        keep_alive = (not stream and status == 200 and self.command == "GET" and getattr(self, "reusable_response", False)
                      and self.request_version == "HTTP/1.1" and not self.close_connection
                      and "close" not in connection_tokens and "Content-Length" not in self.headers
                      and "Transfer-Encoding" not in self.headers)
        if keep_alive and not getattr(self, "keep_alive_slot", False):
            self.keep_alive_slot = self.server.keep_alive_slots.acquire(blocking=False)
            keep_alive = self.keep_alive_slot
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        for key, value in getattr(self, "response_headers", {}).items():
            self.send_header(key, value)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        if not stream or data.length is not None:
            self.send_header("Content-Length", str(data.length if stream else len(data)))
        self.send_header("Connection", "keep-alive" if keep_alive else "close")
        self.end_headers()
        self.close_connection = not keep_alive
        if stream:
            for chunk in data:
                view = memoryview(chunk)
                for start in range(0, len(view), 64 * 1024):
                    self.wfile.write(view[start:start + 64 * 1024])
        elif content_type in ("audio/mp4", "audio/x-matroska", "application/octet-stream"):
            # Bound each socket write on slow transports without copying
            # the digest-prefixed media block into independent byte strings.
            view = memoryview(data)
            for start in range(0, len(view), 64 * 1024):
                self.wfile.write(view[start:start + 64 * 1024])
        else:
            self.wfile.write(data)

    def handle(self):
        try:
            super().handle()
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            # A reused client can disappear while waiting for the next request.
            self.close_connection = True

    def finish(self):
        try:
            super().finish()
        finally:
            if getattr(self, "keep_alive_slot", False):
                self.keep_alive_slot = False
                self.server.keep_alive_slots.release()

    def body(self, limit):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            body = bytearray()
            while True:
                line = self.rfile.readline(64)
                if not re.fullmatch(rb"[0-9a-fA-F]{1,8}\r\n", line):
                    raise RequestError(400)
                amount = int(line, 16)
                if len(body) + amount > limit:
                    raise RequestError(413)
                if amount == 0:
                    if self.rfile.read(2) != b"\r\n":
                        raise RequestError(400)
                    return bytes(body)
                piece = self.rfile.read(amount)
                if len(piece) != amount or self.rfile.read(2) != b"\r\n":
                    raise RequestError(400)
                body += piece
        raw_length = self.headers.get("Content-Length", "")
        if not re.fullmatch(r"[0-9]{1,8}", raw_length):
            raise RequestError(411)
        length = int(raw_length)
        if length > limit:
            raise RequestError(413)
        data = self.rfile.read(length)
        if len(data) != length:
            raise RequestError(400)
        return data

    def dispatch(self):
        route = self.path.split("?")[0].split("/")
        media = self.command == "PUT" and len(route) == 8 and route[5] == "audio"
        if not media:
            return self.dispatch_request()
        if not self.server.media_slots.acquire(blocking=False):
            raise RequestError(429)
        try:
            return self.dispatch_request()
        finally:
            self.server.media_slots.release()

    def dispatch_request(self):
        parts = self.path.split("?")[0].split("/")
        if (parts[:2] == ["", "share"] and self.server.guest_only and self.command == "GET"
                and hasattr(self.server, "library")):
            self.reusable_response = len(parts) == 6 and parts[4] not in ("list", "ping")
            return self.server.library.serve(parts[2:])
        if parts[:3] != ["", "api", "jams"]:
            raise RequestError(404)
        route = parts[3:]
        if self.server.guest_only and not (
                len(route) == 3 and (route[2], self.command) in (
                    ("state", "GET"), ("queue", "POST"), ("feedback", "POST"), ("offer", "PUT")
                )
                or len(route) == 4 and route[2] in ("cover", "track") and self.command == "GET"
                or len(route) == 5 and route[2] in ("audio", "layout") and self.command == "GET"):
            raise RequestError(404)
        if self.server.guest_only and self.command == "PUT" and len(route) == 3 and route[2] == "offer":
            return self.receive_offer(route[0], route[1])
        limit = MAX_ASS if len(route) == 5 and route[2] == "layout" else MAX_SEGMENT
        if self.command == "PUT" and len(route) == 5 and route[2] == "audio":
            limit = 4096 if route[4] == PLAYLIST else MAX_VIDEO_SEGMENT
            if PCM_SEGMENT.fullmatch(route[4]):
                limit = MAX_PCM
        track_upload = self.command == "PUT" and len(route) == 4 and route[2] == "track"
        if track_upload:
            if route[0] != PEER_ROOM or self.server.guest_only:
                raise RequestError(404)
            limit = MAX_MUSIC_COPY_BYTES
        body = self.body(limit) if self.command in ("POST", "PUT") else b""
        with self.server.lock:
            now = time.monotonic()
            rooms = self.server.rooms
            for key in [key for key, room in rooms.items() if now - room.touched > LEASE]:
                del rooms[key]
            if self.command == "POST" and route == ["rooms"]:
                if len(rooms) >= MAX_ROOMS:
                    raise RequestError(503)
                if self.server.peer_invite:
                    if PEER_ROOM in rooms:
                        raise RequestError(409)
                    room = rooms[PEER_ROOM] = Room(guest=secrets.token_urlsafe(16))
                    result = {"room": PEER_ROOM, "accept_pcm": True, "host": room.host, "guest": room.guest}
                    invite = self.server.peer_invite(room.guest)
                    if invite:
                        result["invite"] = invite
                    return 201, result
                key = secrets.token_urlsafe(16)
                room = rooms[key] = Room()
                return 201, {"room": key, "host": room.host, "guest": room.guest}
            if len(route) < 3 or not TOKEN.fullmatch(route[1]):
                raise RequestError(404)
            key, credential, action, *suffix = route
            room = rooms.get(key)
            if not room:
                raise RequestError(404)
            host = hmac.compare_digest(credential, room.host)
            if (host and self.server.guest_only) or (not host and not hmac.compare_digest(credential, room.guest)):
                raise RequestError(404)
            if action == "state" and not suffix:
                if self.command == "GET" and not host:
                    state = dict(room.state)
                    state["guest_count"] = room.guest_count(now, self.headers.get("X-Kairo-Jam-Listener"))
                    state['state_age_ms'] = min(60000, max(0, round((now - room.touched) * 1000)))
                    if state.get("media_kind") == "video":
                        state["delivery_feedback"] = True
                    if (state.get("media_kind") != "video" and not state.get("direct_url")
                            and room.audio_epoch and room.segments and now-room.latest_segment <= 5):
                        state["live_ts"] = True
                        if room.pcm and now-room.latest_pcm <= 4:
                            state["live_pcm"] = room.pcm_format
                    if room.layouts:
                        state["layouts"] = {role: entry[0] for role, entry in room.layouts.items()}
                    state["has_cover"] = bool(room.cover)
                    state["can_offer"] = key == PEER_ROOM and room.uploads < MAX_OFFERS and state.get("media_kind") != "video"
                    state["offer_busy"] = bool(room.offer or room.uploading)
                    if room.tracks:
                        state["track_copies"] = {str(track): len(data) for track, data in room.tracks.items()}
                        state["seekable_copies"] = {str(track): shared_audio_type(data) for track, data in room.tracks.items()}
                    if state["status"] == "playing" and not state.get("direct_url") and not (room.feedback.get(self.headers.get("X-Kairo-Jam-Listener")) or {}).get("original") and room.track_id() not in room.tracks and (not room.playlist or now - room.latest_segment > 5):
                        state["status"] = "buffering"
                    return 200, state
                if self.command == "POST" and host:
                    data = self.json_object(body)
                    state = checked_state(data)
                    ack = integer(data.get("ack", 0), 0, room.sequence)
                    if state["revision"] < room.state["revision"]:
                        raise RequestError(409)
                    if (state.get("media_kind") == "video" and room.state.get("media_kind") != "video"
                            and sum(other.state.get("media_kind") == "video" for other in rooms.values()) >= MAX_VIDEO_ROOMS):
                        raise RequestError(503)
                    if state.get("track", {}).get("id") != room.track_id():
                        room.cover = b""
                        room.layouts.clear()
                    if (state.get('track', {}).get('id') != room.track_id()
                            or state['epoch'] != room.state['epoch']):
                        room.feedback.clear()
                    for role in list(room.layouts):
                        if state.get("subtitles", {}).get(role, {}).get("id") != room.layouts[role][0]:
                            del room.layouts[role]
                    room.state = state
                    if room.tracks:
                        keep = room.copy_ids() if state.get("media_kind") != "video" else set()
                        room.tracks = {track: data for track, data in room.tracks.items() if track in keep}
                    room.touched = now
                    retained_video = (state.get('media_kind') == 'video' and bool(state['epoch'])
                                      and 'paused' in state.get('clock', {})
                                      and state['status'] in ('playing', 'paused', 'buffering'))
                    if state["status"] == "playing" or retained_video:
                        if room.audio_epoch != state["epoch"]:
                            room.clear_audio(state["epoch"])
                    else:
                        room.clear_audio()
                    room.commands = [item for item in room.commands if item["sequence"] > ack
                                     and item["revision"] == state["revision"]
                                     and (state.get("guest_videos") if item["action"] in ("youtube", "local_video") else state["interactive"])]
                    reply = {"commands": room.commands[:1], "guest_count": room.guest_count(now)}
                    if state.get('media_kind') == 'video':
                        reply['watch_feedback'] = room.watch_feedback(now)
                    if room.offer is not None:
                        reply["offer"] = room.offer[0]
                    return 200, reply
            if action == "close" and not suffix and self.command == "POST" and host:
                del rooms[key]
                return 200, {}
            if action == "queue" and not suffix and self.command == "POST" and not host:
                return self.queue_change(room, self.json_object(body))
            if action == 'feedback' and not suffix and self.command == 'POST' and not host:
                room.receive_feedback(self.json_object(body), self.headers.get('X-Kairo-Jam-Listener'), now)
                return 202, {}
            if action == "layout" and len(suffix) == 2 and suffix[0] == room.state["epoch"]:
                role = suffix[1]
                track = room.state.get("subtitles", {}).get(role) if role in ("primary", "secondary") else None
                if not track or not suffix[0] or self.headers.get("X-Kairo-Subtitle") != str(track["id"]):
                    raise RequestError(404)
                if self.command == "PUT" and host:
                    if not body.startswith(b"[Script Info]") or b"[Events]" not in body or b"\x00" in body:
                        raise RequestError(400)
                    room.layouts[role] = (track["id"], body)
                    return 200, {}
                if self.command == "GET" and not host and role in room.layouts:
                    self.compress_layout = "gzip" in [v.strip().lower() for v in self.headers.get("Accept-Encoding", "").split(",")]
                    return 200, room.layouts[role][1], "application/octet-stream"
            if action == "cover" and len(suffix) == 1 and suffix[0] == str(room.track_id()):
                if self.command == "PUT" and host and len(body) == COVER_BYTES:
                    room.cover = body
                    return 200, {}
                if self.command == "GET" and not host and room.cover:
                    return 200, room.cover, "application/octet-stream"
            if host and action == "offer" and len(suffix) == 1 and room.offer and room.offer[0] == suffix[0]:
                if self.command == "GET":
                    return 200, room.offer[1], shared_audio_type(room.offer[1])
                if self.command == "POST":
                    room.offer = None
                    return 200, {}
            if action == "track" and key == PEER_ROOM and len(suffix) == 1:
                identifier = suffix[0]
                if not re.fullmatch(r"[1-9][0-9]{0,15}", identifier):
                    raise RequestError(404)
                track = int(identifier)
                if self.command == "PUT" and host and room.state.get("media_kind") != "video" and track in room.copy_ids():
                    if not shared_audio_type(body):
                        raise RequestError(400)
                    room.tracks[track] = body
                    return 200, {}
                if self.command == "GET" and not host and track in room.tracks:
                    return self.track_response(room.tracks[track])
            if action == "audio" and len(suffix) == 2:
                epoch, name = suffix
                if (key == PEER_ROOM and epoch == room.audio_epoch and EPOCH.fullmatch(epoch)
                        and room.state.get("media_kind") != "video"):
                    if name == "live.pcm" and not host and self.command == "GET" and room.pcm:
                        return 200, LiveMusic(self.server, key, room, epoch, pcm=True), "application/octet-stream"
                    pcm = PCM_SEGMENT.fullmatch(name)
                    if pcm and host and self.command == "PUT":
                        return self.store_pcm(room, pcm, body, now)
                if (name == "live.ts" and not host and self.command == "GET"
                        and EPOCH.fullmatch(epoch) and room.audio_epoch == epoch
                        and room.state.get("media_kind") != "video" and room.segments):
                    return 200, LiveMusic(self.server, key, room, epoch), "video/mp2t"
                return self.audio(room, host, *suffix, body, now)
            raise RequestError(404)

    def receive_offer(self, key, credential):
        listener = self.headers.get("X-Kairo-Jam-Listener", "")
        if key != PEER_ROOM or not TOKEN.fullmatch(listener):
            raise RequestError(404)
        with self.server.lock:
            room = self.server.rooms.get(key)
            if not room or not hmac.compare_digest(credential, room.guest):
                raise RequestError(404)
            if not room.state["interactive"] or room.uploads >= MAX_OFFERS or room.state.get("media_kind") == "video":
                raise RequestError(403)
            if room.offer or room.uploading:
                raise RequestError(409)
            room.uploading = True
        try:
            data = self.body(MAX_MUSIC_COPY_BYTES)
            if not shared_audio_type(data):
                raise RequestError(400)
            with self.server.lock:
                if self.server.rooms.get(key) is not room or not room.state["interactive"]:
                    raise RequestError(403)
                room.offer = (secrets.token_urlsafe(16), data)
                room.uploads += 1
            return 202, {}
        finally:
            with self.server.lock:
                room.uploading = False

    @staticmethod
    def json_object(body):
        data = json.loads(body)
        if not isinstance(data, dict):
            raise RequestError(400)
        return data

    def queue_change(self, room, data):
        state = room.state
        if data.get("action") in ("youtube", "local_video"):
            if state.get("media_kind") != "video" or not state.get("guest_videos"):
                raise RequestError(403)
            video = data.get("video")
            pattern = r"KS1-[A-Za-z0-9_-]{66,96}" if data["action"] == "local_video" else r"[A-Za-z0-9_-]{11}"
            if not isinstance(video, str) or not re.fullmatch(pattern, video):
                raise RequestError(400)
            if data.get("revision") != state["revision"] or room.commands or len(state["queue"]) >= MAX_QUEUE:
                raise RequestError(409)
            return self.enqueue_command(room, {"action": data["action"], "video": video})
        if not state["interactive"]:
            raise RequestError(403)
        if data.get("revision") != state["revision"] or room.commands:
            raise RequestError(409)
        key = integer(data.get("id"), 1, 2**53 - 1)
        queue = state["queue"]
        index = next((i for i, row in enumerate(queue) if row["id"] == key), None)
        action = data.get("action")
        if state.get("media_kind") == "video" and action not in (*PLAYBACK_ACTIONS, "settings"):
            raise RequestError(400)
        if action == "settings":
            if (state.get("media_kind") != "video" or not state.get("playback_controls")
                    or key != room.track_id() or "watch" not in state
                    or state["status"] not in ("paused", "playing", "buffering")):
                raise RequestError(409)
            return self.enqueue_command(room, {"id": key, "action": action,
                                                "settings": checked_watch(data.get("settings"), state["watch"])})
        if action in PLAYBACK_ACTIONS:
            statuses = ('paused', 'playing', 'buffering') if 'paused' in state.get('clock', {}) else ('paused', 'playing')
            if (not state.get("playback_controls") or key != room.track_id()
                    or state["status"] not in statuses):
                raise RequestError(409)
            if state.get('media_kind') == 'video' and action in ('previous', 'next'):
                adjacent = index + (1 if action == 'next' else -1) if index is not None else -1
                if not 0 <= adjacent < len(queue) or queue[adjacent]['place'] == 'unavailable':
                    raise RequestError(400)
            command = {"id": key, "action": action}
            if action == "seek":
                duration = state["track"]["duration"]
                if duration <= 0 or state["track"].get("can_seek") is False or state["track"].get("live") is True:
                    raise RequestError(400)
                command["position"] = integer(data.get("position"), 0, duration)
            return self.enqueue_command(room, command)
        if action not in ("add", "up", "down", "move", "select", "remove") or index is None or queue[index]["place"] == "unavailable":
            raise RequestError(400)
        if action in ("select", "remove"):
            if action == "select" and queue[index]["place"] == "current":
                raise RequestError(400)
            return self.enqueue_command(room, {"id": key, "action": action})
        if action == "move":
            command = {"id": key, "action": action}
            if "before" in data:
                before = integer(data["before"], 1, 2**53 - 1)
                if before == key or not any(row["id"] == before and row["place"] != "unavailable" for row in queue):
                    raise RequestError(400)
                command["before"] = before
            return self.enqueue_command(room, command)
        if action != "add":
            adjacent = index + (1 if action == "down" else -1)
            if (queue[index]["place"] != "next" or not 0 <= adjacent < len(queue)
                    or queue[adjacent]["place"] != "next"):
                raise RequestError(400)
        return self.enqueue_command(room, {"id": key, "action": action})

    def enqueue_command(self, room, command):
        room.sequence += 1
        room.commands.append({"sequence": room.sequence, "revision": room.state["revision"], **command})
        return 202, {}

    def audio(self, room, host, epoch, name, body, now):
        if not EPOCH.fullmatch(epoch) or epoch != room.audio_epoch or not (name == PLAYLIST or SEGMENT.fullmatch(name)):
            raise RequestError(404)
        if self.command == "PUT" and host:
            if name == PLAYLIST:
                # Only accept our encoder's relative segment names. A guest player
                # must never be directed to another origin or file by a manifest.
                lines = body.decode("ascii").splitlines()
                segment_names = [line for line in lines if line and not line.startswith("#")]
                if (not lines or lines[0] != "#EXTM3U" or not segment_names or len(segment_names) > 6
                        or any(name not in room.segments for name in segment_names)
                        or any(not re.fullmatch(r"#[A-Z0-9-]+(?::[0-9.,]+)?", line)
                               for line in lines if line.startswith("#"))):
                    raise RequestError(400)
                room.playlist = body
            else:
                limit = MAX_VIDEO_SEGMENT if room.state.get("media_kind") == "video" else MAX_SEGMENT
                if len(body) > limit:
                    raise RequestError(413)
                if not body or len(body) % 188 or body[0] != 0x47:
                    raise RequestError(400)
                self.store_segment(room, name, body)
                room.latest_segment = now
                self.server.audio_ready.notify_all()
            return 200, {}
        if self.command == "GET" and not host:
            data = room.playlist if name == PLAYLIST else room.segments.get(name)
            if data:
                self.reusable_response = True
                return 200, data, "application/vnd.apple.mpegurl" if name == PLAYLIST else "video/mp2t"
        raise RequestError(404)

    def store_pcm(self, room, match, body, now):
        number, fmt, rate, channels = match.groups()
        number, rate, channels = int(number), int(rate), int(channels)
        frame = channels * (2 if fmt == "s16le" else 4)
        if not 8000 <= rate <= 96000 or not body or len(body) % frame or len(body) > rate * frame:
            raise RequestError(400)
        descriptor = (fmt, rate, channels)
        if room.pcm_format and room.pcm_format != descriptor:
            raise RequestError(409)
        if room.pcm and number <= max(room.pcm):
            if room.pcm.get(number) == body:
                return 200, {}
            raise RequestError(409)
        room.pcm_format = descriptor
        room.pcm[number] = body
        if len(room.pcm) > 6:
            del room.pcm[min(room.pcm)]
        room.latest_pcm = now
        self.server.audio_ready.notify_all()
        return 200, {}

    def store_segment(self, room, name, body):
        segments = dict(room.segments)
        segments[name] = body
        protected = {line.decode("ascii") for line in room.playlist.splitlines() if SEGMENT.fullmatch(line.decode("ascii"))}
        protected.update(sorted(segments)[-4:])
        size = sum(map(len, segments.values()))
        limit = MAX_VIDEO_BUFFER if room.state.get("media_kind") == "video" else 12 * MAX_SEGMENT
        other_bytes = sum(sum(map(len, other.segments.values())) for other in self.server.rooms.values() if other is not room)
        for old in sorted(segments):
            if len(segments) <= 12 and size <= limit and size + other_bytes <= MAX_MEDIA_BUFFER:
                break
            if old not in protected:
                size -= len(segments.pop(old))
        total = size + other_bytes
        if size > limit or total > MAX_MEDIA_BUFFER:
            raise RequestError(503)
        room.segments = segments

    def handle_api(self):
        self.compress_layout = False
        self.reusable_response = False
        self.response_headers = {}
        try:
            reply = self.dispatch()
            if isinstance(reply[1], LiveMusic):
                if not self.server.live_slots.acquire(False):
                    raise RequestError(429)
                try:
                    self.send_payload(*reply)
                finally:
                    self.server.live_slots.release()
            else:
                self.send_payload(*reply)
        except RequestError as error:
            self.send_payload(error.status, {"error": error.status})
        except (ValueError, UnicodeError, RecursionError):
            self.send_payload(400, {"error": 400})
        except OSError:
            pass

    do_GET = do_POST = do_PUT = handle_api


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8785)
    args = parser.parse_args()
    with Relay((args.bind, args.port)) as relay:
        print(f"KAIRO Jams relay listening at {args.bind}:{relay.server_port}", flush=True)
        relay.serve_forever()


if __name__ == "__main__":
    main()
