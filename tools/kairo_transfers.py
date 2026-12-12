"""Original media over an existing Iroh peer. Only local files control publication."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import hmac
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MEDIA = frozenset(("mp3 flac wav m4a ogg opus aac wma aiff alac mka mp2 ac3 ape wv aif "
                   "aifc oga m4b eac3 dts tta dsf amr mkv mp4 avi webm mov m4v ts m2ts "
                   "mpg mpeg wmv flv ogv mts vob asf 3gp 3g2").split())
BLOCK = 1024 * 1024
SHARE_WINDOW = 8
MAX_FILES = 1000
TILE = 40
TILE_BYTES = TILE*TILE*4
MAX_TILES = 24
MAX_SIZE = 2 ** 40


def safe_name(name):
    if not isinstance(name, str) or not 1 <= len(name) <= 220 or name.startswith("."):
        return False
    if re.search(r'[/\\<>:"|?*\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]', name):
        return False
    if re.fullmatch(r"(?i:con|prn|aux|nul|(?:com|lpt)[0-9¹²³])", name.split(".")[0].rstrip()):
        return False
    return name.rpartition(".")[1] and name.rpartition(".")[2].lower() in MEDIA


def media_header(name, data, size=None):
    """Small, bounded container sanity check, independent of the sender's digest."""
    ext = name.rpartition(".")[2].lower()
    if len(data) < 12 or data.startswith((b"MZ", b"\x7fELF", b"PK\x03\x04")):
        return False
    if ext in {"mkv", "mka", "webm"}:
        return data.startswith(b"\x1aE\xdf\xa3") and (b"matroska" in data[:4096] or b"webm" in data[:4096])
    if ext in {"mp4", "m4a", "m4b", "alac", "mov", "m4v", "3gp", "3g2"}:
        return data[4:8] in (b"ftyp", b"moov", b"mdat", b"wide", b"free", b"skip") or (
            ext == "m4v" and data.startswith(b"\x00\x00\x01"))
    if ext in {"ogg", "oga", "ogv", "opus"}:
        return data.startswith(b"OggS\x00")
    if ext in {"wma", "wmv", "asf"}:
        return data.startswith(bytes.fromhex("3026b2758e66cf11a6d900aa0062ce6c"))
    if ext in {"ts", "mts", "m2ts"}:
        return any(data[offset:offset+step*3:step] == b"GGG" for offset, step in ((0, 188), (4, 192), (0, 204)))
    if ext in {"mpg", "mpeg", "vob"}:
        return data.startswith((b"\0\0\x01\xba", b"\0\0\x01\xb3"))
    if ext in {"aif", "aiff", "aifc"}:
        return data.startswith(b"FORM") and data[8:12] in (b"AIFF", b"AIFC")
    if ext == "wav":
        return data[:4] in (b"RIFF", b"RF64", b"RIFX", b"BW64") and data[8:12] == b"WAVE"
    if ext == "avi":
        return data.startswith(b"RIFF") and data[8:12] == b"AVI "
    if ext == "flv":
        return data.startswith(b"FLV\x01")
    if data.startswith(b"ID3"):
        if data[3] not in (2, 3, 4) or max(data[6:10]) > 127:
            return False
        skip = 10 + sum(b << shift for b, shift in zip(data[6:10], (21, 14, 7, 0)))
        if data[3] == 4 and data[5] & 16:
            skip += 10
        # A large embedded picture may span multiple blocks.
        if skip+12 > len(data):
            return ext in {"mp3", "mp2", "flac", "aac", "tta", "ape", "wv"} and skip+12 <= (size or len(data))
        data = data[skip:]
    if ext in {"mp3", "mp2", "aac"}:
        return (data[0] == 255 and data[1] & 224 == 224 and data[1] & 24 != 8) or (
            ext == "aac" and data.startswith(b"ADIF"))
    if ext in {"ac3", "eac3"}:
        return data.startswith(b"\x0bw")
    if ext == "dts":
        return data.startswith((b"\x7f\xfe\x80\x01", b"\xfe\x7f\x01\x80", b"\x1f\xff\xe8\x00", b"\xff\x1f\x00\xe8", b"DTSHDHDR"))
    signatures = {"flac": b"fLaC", "ape": b"MAC ", "tta": b"TTA1", "wv": b"wvpk",
                  "dsf": b"DSD ", "amr": b"#!AMR"}
    return ext in signatures and data.startswith(signatures[ext])


def linked(file):
    return file.is_symlink() or (os.name == "nt" and file.lstat().st_file_attributes & 0x400)


def folder_files(path):
    if linked(path):
        return
    for root, dirs, names in os.walk(path):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and not linked(Path(root)/d))
        for name in sorted(names):
            yield Path(root)/name


def stamp(file, info):
    # Local only. Bind approval to the reviewed path and file identity.
    return hashlib.sha256(os.fsencode(file) + repr((info.st_dev, info.st_ino, info.st_size,
                                                   info.st_mtime_ns)).encode()).hexdigest()


def publish(paths, folder=False, approved=None):
    sources = {}
    seen = set()
    for item in paths:
        path = Path(item)
        candidates = folder_files(path) if folder else [path]
        for file in candidates:
            if not safe_name(file.name) or linked(file) or not file.is_file():
                continue
            file = file.resolve(strict=True)
            if file in seen or (folder and not file.is_relative_to(path.resolve())):
                continue
            with file.open("rb") as stream:
                info = os.fstat(stream.fileno())
                if not 0 < info.st_size <= MAX_SIZE or not media_header(file.name, stream.read(4096), info.st_size):
                    continue
            if approved is not None and stamp(file, info) not in approved:
                raise ValueError("Selection changed")
            if len(sources) >= MAX_FILES:
                raise ValueError("Too many files")
            seen.add(file)
            sources[secrets.token_hex(12)] = (file, info)
    if approved is not None and len(sources) != len(approved):
        raise ValueError("Selection changed")
    return sources


def preview_selection(request):
    sources = publish(request["paths"], request.get("folder"))
    return [{"path": str(path), "size": st.st_size, "stamp": stamp(path, st)}
            for path, st in sources.values()]


def unchanged(info, current):
    return os.path.samestat(info, current) and (info.st_mtime_ns, info.st_size) == (current.st_mtime_ns, current.st_size)


class Rate:
    def __init__(self):
        self.lock = threading.Lock()
        self.at = 0
        self.limit = 0

    def charge(self, size, stopped):
        if not self.limit:
            return
        with self.lock:
            self.at = max(self.at, time.monotonic()) + size / self.limit
            until = self.at
        while self.limit and time.monotonic() < until:
            if stopped():
                raise InterruptedError
            time.sleep(.05)


def small_cover(path):
    """Read only a local, fixed-size KAIRO thumbnail. Never send image containers."""
    source = Path(path)
    if not re.fullmatch(r"thumb-[a-zA-Z0-9_-]+\.bgra", source.name) or linked(source):
        raise ValueError
    with source.open("rb") as handle:
        dims = {320*320*4: (320, 320), 160*90*4: (160, 90)}
        width, height = dims[os.fstat(handle.fileno()).st_size]
        pixels = handle.read(width*height*4)
    if len(pixels) != width*height*4:
        raise ValueError
    # Sample the centre of each cell. Crop landscape previews to the square.
    points = [(2*i+1)*height//(2*TILE) for i in range(TILE)]
    return b"".join(pixels[o:o+4] for y in points for x in points
                    for o in [(y*width+(width-height)//2+x)*4])


class Library:
    def __init__(self):
        self.key = secrets.token_urlsafe(16)
        self.sources = {}
        self.track = 0
        self.current = 1
        self.visitors = {}
        self.remaining = {}
        self.wanted = {}
        self.tiles = {}
        self.closing = False
        self.standalone = False
        self.sent = 0
        self.rate = Rate()
        self.guard = threading.Lock()
        self.slots = threading.BoundedSemaphore(SHARE_WINDOW)

    def end_share(self):
        # Keep the authenticated control path alive briefly after revoking data.
        with self.guard:
            self.closing = True
            self.sources = {}
            return any(time.monotonic()-v < 10 for v in self.visitors.values())

    def serve(self, route):
        if len(route) != 4 or not hmac.compare_digest(self.key, route[0]):
            return 404, {}
        _, visitor, ident, block = route
        if not re.fullmatch("[a-f0-9]{24}", visitor):
            return 400, {}
        with self.guard:
            self.visitors = {k: v for k, v in self.visitors.items() if time.monotonic()-v < 30}
            if len(self.visitors) >= 32 and visitor not in self.visitors:
                return 429, {}
            if self.closing:
                return 410, {}
            self.visitors[visitor] = time.monotonic()
            self.wanted = {k: v for k, v in self.wanted.items() if k in self.visitors}
            self.remaining = {k: v for k, v in self.remaining.items() if k in self.visitors}
            if self.standalone and ident == "tiles":
                parts = block.split("-", MAX_TILES+1)
                if (not 2 <= len(parts) <= MAX_TILES+1 or not re.fullmatch("[0-9]{1,16}", parts[0])
                        or any(not re.fullmatch("[0-9]{1,4}", k) or not 1 <= int(k) <= len(self.sources)
                               for k in parts[1:])):
                    return 400, {}
                self.remaining[visitor] = min(MAX_FILES * MAX_SIZE, int(parts[0]))
                indices = set(map(int, parts[1:]))
                if visitor in self.wanted and time.monotonic()-self.wanted[visitor][0] < 1:
                    return 200, b"", "application/octet-stream"
                self.wanted[visitor] = (time.monotonic(), indices-self.tiles.keys())
                budget = max(1, self.rate.limit//(TILE_BYTES+2)) if self.rate.limit else MAX_TILES
                body = b"".join(i.to_bytes(2, "big")+self.tiles[i]
                                for i in sorted(indices.intersection(self.tiles))[:budget])
                return 200, body, "application/octet-stream"
            if self.standalone and ident == "ping" and re.fullmatch("[0-9]{1,16}", block):
                self.remaining[visitor] = min(MAX_FILES * MAX_SIZE, int(block))
                return 200, {}
        sources = self.sources
        if ident == "list" and block == "0":
            return 200, {"heartbeat": self.standalone, "tiles": self.standalone, "track": self.track, "current": self.current, "files": [
                {"id": k, "name": p.name, "size": st.st_size} for k, (p, st) in sources.items()]}
        if ident not in sources or not re.fullmatch("[0-9]{1,7}", block):
            return 404, {}
        path, st = sources[ident]
        offset = int(block)*BLOCK
        if offset >= st.st_size:
            return 416, {}
        if not self.slots.acquire(False):
            return 429, {}
        try:
            with path.open("rb") as file:
                if not unchanged(st, os.fstat(file.fileno())):
                    return 409, {}
                file.seek(offset)
                # Reserve the digest prefix so sending a block needs no second full-size copy.
                payload = bytearray(32 + min(BLOCK, st.st_size-offset))
                data = memoryview(payload)[32:]
                if file.readinto(data) != len(data) or not unchanged(st, os.fstat(file.fileno())):
                    return 409, {}
            self.rate.charge(len(data), lambda: sources is not self.sources)
            if self.sources is not sources:
                return 404, {}
            with self.guard:
                self.sent += len(data)
            payload[:32] = hashlib.sha256(data).digest()
            return 200, payload, "application/octet-stream"
        except OSError:
            return 409, {}
        finally:
            self.slots.release()


def manifest(raw):
    value = json.loads(raw)
    entries = value["files"]
    if not isinstance(entries, list) or len(entries) > MAX_FILES:
        raise ValueError
    files = {}
    for item in entries:
        k, size, name = item["id"], item["size"], item["name"]
        if not re.fullmatch("[a-f0-9]{24}", k) or type(size) is not int or not 0 < size <= MAX_SIZE or not safe_name(name):
            raise ValueError
        if k in files:
            raise ValueError("Duplicate file ID")
        files[k] = dict(id=k, name=name, size=size)
    return files, int(value.get("track", 0)), int(value.get("current", 1))


class Download:
    def __init__(self, service, file, destination, mode):
        self.service = service
        self.file = file
        self.folder = Path(destination)
        self.mode = mode
        self.cancelled = False
        self.paused = False
        self.priority = None
        self.blocks = set()
        self.pending = {}
        self.window = 1
        self.result = dict(file, status="Queued", done=0, speed=0, mode=mode)
        self.temp = None
        self.lock = threading.Condition()
        self.key = secrets.token_hex(20)
        self.thread = service.pool.submit(self.run)

    def request(self, i, pos, count):
        # Only the writer touches the output file. Bound memory and readahead
        # even when the player jumps to a distant range.
        if i not in self.pending:
            if len(self.pending) >= self.window:
                self.pending.pop(max(self.pending)).cancel()
            self.pending[i] = self.service.fetchers.submit(self.service.get, self.file["id"], i, BLOCK+32)
        cursor = pos
        while len(self.pending) < self.window and cursor < count:
            if cursor not in self.pending and cursor not in self.blocks:
                self.pending[cursor] = self.service.fetchers.submit(
                    self.service.get, self.file["id"], cursor, BLOCK+32)
            cursor += 1
        return self.pending.pop(i).result()

    def work(self):
        total = self.file["size"]
        count = (total + BLOCK-1)//BLOCK
        pos = 0
        start, previous = time.monotonic(), 0
        if not self.folder.is_dir():
            raise OSError
        if shutil.disk_usage(self.folder).free < total:
            self.result.update(status="Not enough space")
            return
        fd, tmp = tempfile.mkstemp(dir=self.folder, prefix=".kairo-", suffix=".part")
        self.temp = Path(tmp)
        with os.fdopen(fd, "wb", buffering=0) as out:
            while not self.cancelled and len(self.blocks) < count:
                if self.paused:
                    self.result.update(status="Paused", speed=0)
                    time.sleep(.15)
                    continue
                while pos in self.blocks:
                    pos += 1
                with self.lock:
                    # Even a seek to the end must wait for the container header.
                    i = 0
                    if self.blocks:
                        i = self.priority if self.priority is not None and self.priority not in self.blocks else pos
                        self.priority = None
                try:
                    status, payload = self.request(i, pos, count)
                    if self.cancelled:
                        return
                    if status in (404, 409, 410, 416):
                        self.result.update(status="Share ended or changed", speed=0)
                        return
                    if status != 200:
                        raise OSError
                    data = memoryview(payload)[32:]
                    if len(data) != min(BLOCK, total-i*BLOCK) or not hmac.compare_digest(
                            hashlib.sha256(data).digest(), payload[:32]):
                        self.result.update(status="Integrity check failed", speed=0)
                        return
                    if i == 0 and not media_header(self.file["name"], payload[32:32+4096], total):
                        self.result.update(status="Invalid media header", speed=0)
                        return
                except (OSError, http.client.HTTPException):
                    self.window = max(1, self.window//2)
                    self.result.update(status="Reconnecting", speed=0)
                    time.sleep(1)
                    continue
                # Validate block zero before allowing any other block onto the wire.
                if self.service.standalone and self.mode == "Save" and not self.service.rate.limit:
                    self.window = min(SHARE_WINDOW, self.window + 3)
                else:
                    self.window = min(4, self.window + 1)
                self.service.rate.charge(len(data), lambda: self.cancelled)
                if self.cancelled:
                    return
                out.seek(i*BLOCK)
                if out.write(data) != len(data):
                    raise OSError
                with self.lock:
                    self.blocks.add(i)
                    self.lock.notify_all()
                now = time.monotonic()
                done = self.result["done"]+len(data)
                if now-start >= .35:
                    self.result["speed"] = int((done-previous)/(now-start))
                    previous, start = done, now
                self.result.update(status="Downloading", done=done)
            if self.cancelled:
                return
            os.fsync(out.fileno())
        if self.mode != "Original quality":
            name = Path(self.file["name"])
            for number in range(1000):
                dest = self.folder / (name.name if not number else f"{name.stem} ({number}){name.suffix}")
                try:
                    # Atomic create without replacing an existing file.
                    if os.name == "nt":
                        os.rename(self.temp, dest)
                    else:
                        os.link(self.temp, dest)
                        self.temp.unlink()
                    self.temp = None
                    self.result["path"] = str(dest)
                    break
                except FileExistsError:
                    continue
            else:
                raise OSError
        self.result.update(status="Complete", speed=0)

    def run(self):
        try:
            if not self.cancelled:
                self.work()
        except OSError:
            self.result.update(status="Cannot save file", speed=0)
        finally:
            for future in self.pending.values():
                future.cancel()
            self.pending.clear()
            if self.cancelled or self.result["status"] != "Complete":
                self.clean()

    def clean(self):
        if self.temp:
            try:
                self.temp.unlink(missing_ok=True)
            except OSError:
                pass

    def cancel(self):
        self.cancelled = True
        with self.lock:
            self.lock.notify_all()
        if self.thread.done():
            self.clean()

    def stream(self, handler):
        total = self.file["size"]
        match = re.fullmatch(r"bytes=(\d{1,14})-(\d{0,14})", handler.headers.get("Range", ""))
        start = int(match[1]) if match else 0
        end = min(total-1, int(match[2])) if match and match[2] else total-1
        if start > end:
            return handler.send_error(416)
        handler.send_response(206 if match else 200)
        handler.send_header("Accept-Ranges", "bytes")
        handler.send_header("Content-Type", "application/octet-stream")
        handler.send_header("Content-Length", str(end-start+1))
        if match:
            handler.send_header("Content-Range", f"bytes {start}-{end}/{total}")
        handler.end_headers()
        if handler.command == "HEAD":
            return
        while start <= end and not self.cancelled:
            block = start//BLOCK
            with self.lock:
                while block not in self.blocks:
                    if self.cancelled or self.thread.done():
                        return
                    self.priority = block
                    self.lock.wait(.25)
            with Path(self.result.get("path") or self.temp).open("rb") as file:
                file.seek(start)
                data = file.read(min(end-start+1, BLOCK-start%BLOCK))
            if not data:
                return
            handler.wfile.write(data)
            start += len(data)


class LocalPlayer(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        for job in list(self.server.service.jobs.values()):
            if self.path == "/"+job.key+Path(job.file["name"]).suffix and job.mode in ("Original quality", "Download first"):
                try:
                    job.stream(self)
                except OSError:
                    pass
                return
        self.send_error(404)

    do_HEAD = do_GET


class Transfers:
    def __init__(self, status, port, library=None, token=None, invite=None):
        self.config = status.with_suffix(".share")
        self.progress = status.with_suffix(".progress")
        self.port = port
        self.library = library
        self.token = token
        self.invite = invite
        self.jobs = {}
        self.pool = ThreadPoolExecutor(max_workers=3)
        self.fetchers = None
        self.local = threading.local()
        self.connections = set()
        self.connection_lock = threading.Lock()
        self.standalone = False
        self.heartbeat = False
        self.tile_support = False
        self.visible = []
        self.tile_cache = {}
        self.tile_dir = None
        self.attempts = {}
        self.ended = False
        self.last_contact = time.monotonic()
        self.sample_time = self.last_contact
        self.last_sent = self.speed = 0
        self.rate = Rate()
        self.listener = secrets.token_hex(12)
        self.stop = threading.Event()
        self.player = None
        self.files = {}
        self.track = 0
        self.current = 1
        self.message = "Connecting"
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def get(self, ident, block, limit):
        control = ident in ("list", "ping", "tiles")
        conn = None if control else getattr(self.local, "conn", None)
        if conn is None:
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5 if ident in ("ping", "tiles") else 20)
        self.local.conn = None
        with self.connection_lock:
            self.connections.discard(conn)
        try:
            conn.request("GET", f"/share/{self.token}/{self.listener}/{ident}/{block}")
            result = conn.getresponse()
            data = result.read(limit+1)
            if len(data) > limit or result.length:
                raise OSError
            if result.status == 200:
                self.last_contact = time.monotonic()
                if not control and not result.will_close:
                    with self.connection_lock:
                        if not self.stop.is_set():
                            self.connections.add(conn)
                            self.local.conn = conn
            return result.status, data
        finally:
            if self.local.conn is None:
                conn.close()

    def disconnected(self, message):
        self.message = message
        self.files = {}
        self.ended = True
        for job in self.jobs.values():
            if job.result["status"] != "Complete":
                job.cancel()

    def receive_tiles(self, data, indices):
        record = TILE_BYTES+2
        if self.stop.is_set() or len(data) % record or len(data) > record*len(indices):
            return
        files = list(self.files)
        for start in range(0, len(data), record):
            index = int.from_bytes(data[start:start+2], "big")
            if index not in indices or not 1 <= index <= len(files) or index in self.tile_cache:
                continue
            if self.tile_dir is None:
                self.tile_dir = tempfile.TemporaryDirectory(prefix="kairo-covers-")
            target = Path(self.tile_dir.name)/f"{index}.bgra"
            target.write_bytes(data[start+2:start+record])
            self.tile_cache[index] = str(target)
            self.files[files[index-1]]["cover"] = str(target)

    def refresh(self):
        try:
            if self.heartbeat:
                remaining = sum(j.file["size"]-j.result["done"] for j in self.jobs.values()
                                if not j.paused and not j.thread.done())
                indices = [i for i in self.visible if i not in self.tile_cache and self.attempts.get(i, 0) < 10]
                if indices and self.tile_support:
                    for i in indices:
                        self.attempts[i] = self.attempts.get(i, 0)+1
                    query = "-".join(map(str, [remaining, *indices]))
                    status, data = self.get("tiles", query, len(indices)*(TILE_BYTES+2))
                    if status == 200:
                        try:
                            self.receive_tiles(data, indices)
                        except OSError:
                            self.tile_support = False
                    elif status != 410:
                        self.tile_support = False
                else:
                    status, data = self.get("ping", remaining, 4096)
            else:
                status, data = self.get("list", 0, 2_000_000)
            if status == 410 and self.standalone:
                return self.disconnected("Sender ended sharing")
            if status == 404 and not self.standalone:
                self.files = {}
                self.message = "No originals shared"
            elif status != 200:
                raise OSError
            else:
                if not self.heartbeat:
                    self.files, self.track, self.current = manifest(data)
                    flags = json.loads(data)
                    self.heartbeat = self.standalone and flags.get("heartbeat") is True
                    self.tile_support = self.heartbeat and flags.get("tiles") is True
                self.message = "Connected" if self.files else "No originals shared"
        except (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, RecursionError):
            if self.standalone and time.monotonic()-self.last_contact >= 25:
                return self.disconnected("Sender unreachable")
            self.message = "Reconnecting"

    def update(self, config):
        self.standalone = config.get("standalone") is True
        limit = max(0, min(int(config.get("limit", 0)), 1048576))*1024
        if self.library:
            self.library.standalone = self.standalone
            self.library.rate.limit = limit
            if config.get("key"):
                self.library.key = config["key"]
            paths = config.get("paths") or []
            self.library.track = config.get("track", 0)
            self.library.current = config.get("current", 1)
            if self.selection != paths:
                with self.library.guard:
                    self.library.tiles.clear()
                    self.library.wanted.clear()
                    self.library.sources = {}
                self.selection = None
                approved = set(config["approved"]) if "approved" in config else None
                sources = publish(paths, config.get("folder"), approved)
                with self.library.guard:
                    if not self.library.closing:
                        self.library.sources = sources
                self.selection = paths
            if self.standalone:
                # This mapping is written exclusively by the local sender UI.
                for number, path in (config.get("covers") or {}).items():
                    try:
                        index = int(number)
                        if 1 <= index <= len(self.library.sources) and index not in self.library.tiles:
                            tile = small_cover(path)
                            with self.library.guard:
                                self.library.tiles[index] = tile
                    except (OSError, ValueError, KeyError, TypeError):
                        continue
            self.message = "Sharing" if self.library.sources else "No files shared"
            return
        self.rate.limit = limit
        self.visible = [i for i in (config.get("visible") or [])[:MAX_TILES]
                        if type(i) is int and 1 <= i <= len(self.files)]
        if config.get("key"):
            self.token = config["key"]
        requests = config.get("jobs") or {}
        for ident, job in list(self.jobs.items()):
            if ident not in requests:
                job.cancel()
                del self.jobs[ident]
        for ident, opts in requests.items():
            if ident in self.files and ident not in self.jobs:
                mode = opts.get("mode", "Save")
                if mode != "Save" and not self.player:
                    self.player = ThreadingHTTPServer(("127.0.0.1", 0), LocalPlayer)
                    self.player.service = self
                    threading.Thread(target=self.player.serve_forever, daemon=True).start()
                if self.fetchers is None:
                    # A single worker budget across all files in this session.
                    self.fetchers = ThreadPoolExecutor(max_workers=SHARE_WINDOW if self.standalone else 4)
                self.jobs[ident] = Download(self, self.files[ident], opts["folder"], mode)
            if ident in self.jobs:
                self.jobs[ident].paused = opts.get("paused", False)

    def snapshot(self):
        if self.library:
            s = self.library
            with s.guard:
                now = time.monotonic()
                active = sum(now-v < 10 for v in s.visitors.values())
                wanted = set()
                for stamp, indices in s.wanted.values():
                    if now-stamp < 5:
                        wanted.update(indices)
                wanted.difference_update(s.tiles)
                remaining = sum(s.remaining.get(k, 0) for k, v in s.visitors.items() if now-v < 10)
                if now-self.sample_time >= 1:
                    self.speed = int((s.sent-self.last_sent)/(now-self.sample_time))
                    self.sample_time, self.last_sent = now, s.sent
            return dict(message=self.message, invite=self.invite, recipients=active, wanted=sorted(wanted)[:MAX_TILES],
                        sent=s.sent, count=len(s.sources), speed=self.speed, remaining=remaining)
        results = []
        for job in self.jobs.values():
            row = job.result.copy()
            if job.file.get("cover"):
                row["cover"] = job.file["cover"]
            if self.player and (row["status"] == "Complete" or
                    job.mode == "Original quality" and row["status"] == "Downloading"):
                if job.mode in ("Original quality", "Download first"):
                    row["url"] = f"http://127.0.0.1:{self.player.server_port}/{job.key}"+Path(job.file["name"]).suffix
            results.append(row)
        return dict(message=self.message, ended=self.ended, files=list(self.files.values()), track=self.track, current=self.current, jobs=results)

    def run(self):
        self.selection = None
        last, refresh, previous = None, 0, None
        while not self.stop.wait(.25):
            try:
                if not self.config.exists():
                    continue
                raw = self.config.read_bytes()
                if last != raw and not self.ended:
                    self.update(json.loads(raw))
                    last = raw
                if not self.library and not self.ended and time.monotonic() >= refresh:
                    self.refresh()
                    refresh = time.monotonic()+(1.5 if self.heartbeat else 5)
                data = json.dumps(self.snapshot(), ensure_ascii=True)
                if previous != data and not self.stop.is_set():
                    temp = self.progress.with_suffix(".pending")
                    temp.write_text(data, encoding="ascii")
                    os.replace(temp, self.progress)
                    previous = data
            except (OSError, TypeError, ValueError, KeyError):
                previous = None
                self.message = "Check selected files or folder"
                try:
                    self.progress.write_text(json.dumps(dict(message=self.message)), encoding="ascii")
                except OSError:
                    pass

    def close(self):
        self.stop.set()
        self.thread.join(timeout=.6)
        if self.library:
            self.library.sources = {}
        for job in list(self.jobs.values()):
            job.cancel()
        self.pool.shutdown(wait=False, cancel_futures=True)
        if self.fetchers is not None:
            self.fetchers.shutdown(wait=False, cancel_futures=True)
        with self.connection_lock:
            for conn in self.connections:
                conn.close()
            self.connections.clear()
        if self.player:
            self.player.shutdown()
            self.player.server_close()
        if self.tile_dir:
            self.tile_dir.cleanup()
        for file in (self.progress, self.config, self.progress.with_suffix(".pending")):
            file.unlink(missing_ok=True)
