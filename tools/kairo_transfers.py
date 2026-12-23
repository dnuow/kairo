"""Original media over an existing Iroh peer. Only local files control publication."""
from concurrent.futures import CancelledError, ThreadPoolExecutor
import errno
import hashlib
import hmac
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import stat
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MEDIA = frozenset(("mp3 flac wav m4a ogg opus aac wma aiff alac mka mp2 ac3 ape wv aif "
                   "aifc oga m4b eac3 dts tta dsf amr mkv mp4 avi webm mov m4v ts m2ts "
                   "mpg mpeg wmv flv ogv mts vob asf 3gp 3g2").split())
BLOCK = 1024 * 1024
# Use smaller authenticated ranges on high-latency room links. Standalone
# checkpoint offsets and legacy peers always keep the original 1 MiB unit.
ROOM_BLOCK = 128 * 1024
BURST_BYTES = 32 * BLOCK
SHARE_WINDOW = 8
FAST_WINDOW = 12
HASH_BATCH = 32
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


class BlockStream:
    """Length-delimited run of individually verified blocks, without buffering the run."""
    def __init__(self, library, route, sources, start, count, unit, total):
        self.library, self.route, self.sources = library, route, sources
        self.start, self.count, self.unit = start, count, unit
        self.length = min(total-start*unit, count*unit) + 32*count

    def __iter__(self):
        prefix = "r" if self.unit == ROOM_BLOCK else ""
        for index in range(self.start, self.start+self.count):
            if self.library.sources is not self.sources:
                return
            # Recheck revocation, identity, limits and file metadata per block.
            reply = self.library.serve([*self.route[:3], prefix+str(index)])
            if reply[0] != 200 or self.library.sources is not self.sources:
                return
            yield reply[1]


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
        self.slots = threading.BoundedSemaphore(FAST_WINDOW)
        self.proofs = threading.BoundedSemaphore(2)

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
            return 200, {"window": FAST_WINDOW, "burst": 1, "room_block": ROOM_BLOCK if not self.standalone else 0, "resume": self.standalone, "heartbeat": self.standalone, "tiles": self.standalone, "track": self.track, "current": self.current, "files": [
                {"id": k, "name": p.name, "size": st.st_size} for k, (p, st) in sources.items()]}
        # Fixed-size digest pages avoid sending previously saved media again.
        proof = re.fullmatch(r"h([0-9]{1,7})-([0-9]{1,2})", block)
        if self.standalone and proof and ident in sources:
            first, count = map(int, proof.groups())
            path, st = sources[ident]
            if not 1 <= count <= HASH_BATCH or (first+count-1)*BLOCK >= st.st_size:
                return 416, {}
            # Leave regular download slots available during large rechecks.
            if not self.proofs.acquire(False):
                return 429, {}
            try:
                hashes = bytearray()
                with path.open("rb") as stream:
                    stream.seek(first*BLOCK)
                    for i in range(first, first+count):
                        if self.sources is not sources or not unchanged(st, os.fstat(stream.fileno())):
                            return 409, {}
                        hashes.extend(hashlib.sha256(stream.read(BLOCK)).digest())
                    if not unchanged(st, os.fstat(stream.fileno())) or self.sources is not sources:
                        return 409, {}
                return 200, bytes(hashes), "application/octet-stream"
            except OSError:
                return 409, {}
            finally:
                self.proofs.release()
        run = re.fullmatch(r"b(r?)([0-9]{1,7})-([0-9]{1,3})", block)
        if run:
            if ident not in sources or (run[1] and self.standalone):
                return 404, {}
            unit = ROOM_BLOCK if run[1] else BLOCK
            start, count = int(run[2]), int(run[3])
            total = sources[ident][1].st_size
            if (start < 1 or not 1 <= count <= BURST_BYTES//unit
                    or (start+count-1)*unit >= total):
                return 416, {}
            return 200, BlockStream(self, route, sources, start, count, unit, total), "application/octet-stream"
        small = not self.standalone and block.startswith("r")
        if small:
            block = block[1:]
        if ident not in sources or not re.fullmatch("[0-9]{1,7}", block):
            return 404, {}
        path, st = sources[ident]
        unit = ROOM_BLOCK if small else BLOCK
        offset = int(block)*unit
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
                payload = bytearray(32 + min(unit, st.st_size-offset))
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


# Save only a local file identity. Never persist the invite, peer or source path.
def checkpoint(folder, file):
    base = Path(os.environ.get("LOCALAPPDATA") or os.environ.get("XDG_STATE_HOME") or Path.home()/".local/state")
    identity = json.dumps([str(folder), file["name"], file["size"]])
    return base/"KAIRO"/"partials"/(hashlib.sha256(identity.encode()).hexdigest()+".json")


def previous_part(folder, record, total):
    try:
        name, dev, ino = json.loads(record.read_bytes())
        if not re.fullmatch(r"\.kairo-[a-zA-Z0-9_-]+\.part", name):
            return
        path = folder/name
        info = path.lstat()
        if (stat.S_ISREG(info.st_mode) and not linked(path) and info.st_nlink == 1
                and (info.st_dev, info.st_ino) == (dev, ino) and ino and info.st_size <= total):
            return path, info
    except (OSError, ValueError, TypeError, RecursionError):
        return


def lock_part(stream):
    if os.name == "nt":
        import msvcrt
        msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
    else:
        import fcntl
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)


class Download:
    unit = BLOCK
    burst = False

    def __init__(self, service, file, destination, mode, verify_only=False):
        self.service = service
        self.file = file
        if (getattr(service, "room_blocks", False) and not service.standalone
                and (service.route == "Relayed" or (service.latency or 0) >= 200)):
            self.unit = ROOM_BLOCK
        self.folder = Path(destination)
        self.mode = mode
        self.verify_only = verify_only
        self.keep = False
        self.attempt = None
        self.record = checkpoint(self.folder.resolve(), file) if service.resume and mode == "Save" else None
        self.cancelled = False
        self.paused = False
        self.priority = None
        self.blocks = set()
        self.pending = {}
        self.block_stream = None
        self.burst = (mode in ("Save", "Download first") and getattr(service, "burst", False)
                      and not service.rate.limit and (service.route == "Relayed" or (service.latency or 0) >= 40))
        self.window = 1
        self.fast = False
        self.clean_blocks = 0
        self.result = dict(file, status="Queued", done=0, speed=0, mode=mode)
        self.temp = None
        self.lock = threading.Condition()
        self.key = secrets.token_hex(20)
        self.thread = service.pool.submit(self.run)

    def relay_ceiling(self, ceiling, elapsed):
        # Budget two round trips plus the active writer. Round up partial
        # blocks so fast high-latency paths are not starved by truncation.
        speed, rtt = self.result.get("speed", 0), self.service.latency
        # A multi-second block is bandwidth-bound. More simultaneous
        # blocks on the same relay can starve even the liveness requests.
        if self.unit == ROOM_BLOCK:
            # Pipeline one extra small range to cover tunnel setup. Yield to
            # live playback when control replies or range reads stall.
            if self.service.playback_active and (elapsed > 1 or (rtt or 0) >= 800):
                return 1
            if elapsed > .7 or (rtt or 0) >= 800:
                return min(2, ceiling)
        if elapsed > 2 or (rtt is not None and rtt >= 1500):
            return 1
        if elapsed > .7 or (speed and speed < self.unit):
            return min(ceiling, 2)
        if speed and rtt is not None:
            unit = 1000 * self.unit
            budget = 2 + (2 * speed * rtt + unit - 1) // unit
            if self.fast and (not self.result.get("retries") or getattr(self, "clean_blocks", 0) >= 12):
                ceiling = self.service.window
            return min(ceiling, max(3, budget))
        return min(ceiling, 4) if elapsed > .5 else ceiling

    def fetch(self, i):
        block = f"r{i}" if self.unit == ROOM_BLOCK else i
        return self.service.fetchers.submit(self.service.get, self.file["id"], block, self.unit+32)

    def close_stream(self):
        if self.block_stream:
            self.block_stream.close()
            self.block_stream = None

    def read_run(self, start, count):
        # Only sequential saves use this path. Never read past a gap in
        # a verified resume, or issue a burst before accepting block zero.
        budget = 8*BLOCK if self.service.playback_active else BURST_BYTES
        end = min(count, start+budget//self.unit)
        for index in range(start+1, end):
            if index in self.blocks:
                end = index
                break
        ident, total = self.file["id"], self.file["size"]
        code = "br" if self.unit == ROOM_BLOCK else "b"
        service = self.service
        url = f"/share/{service.token}/{service.listener}/{ident}/{code}{start}-{end-start}"
        conn = http.client.HTTPConnection("127.0.0.1", service.port, timeout=20)
        try:
            conn.request("GET", url)
            with conn.getresponse() as response:
                expected = min(total, end*self.unit)-start*self.unit+32*(end-start)
                if response.status != 200 or response.length != expected:
                    raise OSError("Burst unavailable")
                for index in range(start, end):
                    length = 32+min(self.unit, total-index*self.unit)
                    payload = response.read(length)
                    if len(payload) != length:
                        raise OSError("Interrupted burst")
                    service.last_contact = time.monotonic()
                    yield index, payload
        finally:
            conn.close()

    def request(self, i, pos, count):
        if self.burst and i and i == pos:
            item = next(self.block_stream, None) if self.block_stream else None
            if item is None:
                self.block_stream = self.read_run(i, count)
                item = next(self.block_stream, None)
            if item is None or item[0] != i:
                raise OSError("Non-sequential burst")
            return 200, item[1]
        # Only the writer touches the output file. Bound memory and readahead
        # even when the player jumps to a distant range.
        if i != pos:
            for block, future in list(self.pending.items()):
                if not i <= block < i+self.window and future.cancel():
                    del self.pending[block]
        if i not in self.pending:
            if len(self.pending) >= self.window and i != pos:
                self.pending.pop(max(self.pending)).cancel()
            self.pending[i] = self.fetch(i)
        # Keep the next decoder reads hot after a range seek. Fill gaps
        # sequentially again as soon as the player stops asking for data.
        cursor = i+1 if i != pos else pos
        self.prefetch(cursor, count)
        return self.pending.pop(i).result()

    def prefetch(self, cursor, count):
        while len(self.pending) < self.window and cursor < count:
            if cursor not in self.pending and cursor not in self.blocks:
                self.pending[cursor] = self.fetch(cursor)
            cursor += 1

    def open_part(self):
        saved = self.record and previous_part(self.folder, self.record, self.file["size"])
        if saved:
            path, before = saved
            stream = path.open("r+b", buffering=0)
            try:
                lock_part(stream)
                current = os.fstat(stream.fileno())
                if not os.path.samestat(before, current) or current.st_nlink != 1 or linked(path):
                    raise OSError("Partial file changed")
            except BaseException:
                stream.close()
                raise
            self.temp = path
            return stream
        fd, tmp = tempfile.mkstemp(dir=self.folder, prefix=".kairo-", suffix=".part")
        self.temp = Path(tmp)
        stream = os.fdopen(fd, "w+b", buffering=0)
        if self.record:
            try:
                lock_part(stream)
                self.record.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                info = os.fstat(fd)
                with tempfile.NamedTemporaryFile(dir=self.record.parent, delete=False) as stage:
                    stage.write(json.dumps([self.temp.name, info.st_dev, info.st_ino]).encode())
                os.replace(stage.name, self.record)
            except OSError:
                self.record = None  # Saving still works without a writable state folder.
        return stream

    def verify_partial(self, out, total):
        # Only sequential downloads persist. Compare every full block against
        # this offer, including after a new invite or an unclean shutdown.
        length = os.fstat(out.fileno()).st_size
        count = (length + (BLOCK-1 if length == total else 0)) // BLOCK
        if not count:
            return
        self.result.update(status="Checking saved blocks", speed=0)
        for first in range(0, count, HASH_BATCH):
            n = min(HASH_BATCH, count-first)
            while not self.cancelled:
                try:
                    status, hashes = self.service.get(self.file["id"], f"h{first}-{n}", n*32)
                    if status == 200 and len(hashes) == n*32:
                        break
                    if status in (400, 404, 409, 410, 416) or status == 200:
                        self.result.update(status="Share ended or changed")
                        return False
                except (OSError, http.client.HTTPException):
                    pass
                self.retry()
            if self.wait_paused():
                return False
            for index in range(n):
                if self.cancelled:
                    return False
                i = first+index
                data = out.read(min(BLOCK, total-i*BLOCK))
                if (len(data) != min(BLOCK, total-i*BLOCK)
                        or not hmac.compare_digest(hashlib.sha256(data).digest(), hashes[index*32:index*32+32])
                        or (not i and not media_header(self.file["name"], data[:4096], total))):
                    return
                self.blocks.add(i)
                self.result.update(done=out.tell(), reused=out.tell(), status="Checking saved blocks")

    def wait_paused(self):
        while self.paused and not self.cancelled:
            self.result.update(status="Paused", speed=0)
            if self.service.stop.wait(.15):
                return True
        return self.cancelled

    def retry(self):
        self.fast = False
        self.clean_blocks = 0
        # For a sequential original, retry only the failed range. Later
        # responses may already be here. They still go through SHA-256 and
        # the ordered writer. Cancel queued work on a congested connection.
        for index, future in list(self.pending.items()):
            if future.cancel() or self.mode != "Save" or not self.service.standalone:
                del self.pending[index]
        self.window = max(1, self.window//2)
        self.result.update(status="Reconnecting", speed=0, retries=self.result.get("retries", 0)+1)
        if self.service.stop.wait(1) and not self.cancelled:
            self.cancel(keep=True)

    def forget(self):
        if self.record:
            try:
                if json.loads(self.record.read_bytes())[0] == self.temp.name:
                    self.record.unlink()
            except (OSError, ValueError, TypeError, IndexError, KeyError):
                pass

    def reuse_existing(self, total):
        # Never trust a filename or offer stamp as proof of identity.
        path = self.folder / self.file["name"]
        try:
            if not path.is_file() or linked(path) or path.stat().st_size != total:
                return False
            with path.open("rb") as source:
                before = os.fstat(source.fileno())
                if before.st_size != total:
                    return False
                if self.verify_partial(source, total) is False:
                    return True  # cancelled or remote offer withdrawn
                after = path.stat()
                if (self.result["done"] == total and os.path.samestat(before, after)
                        and before.st_mtime_ns == after.st_mtime_ns
                        and after.st_size == total and not linked(path)):
                    self.result.update(status="Complete", path=str(path), duplicate=True)
                    return True
        except OSError:
            pass  # Permission or concurrent rename. Use normal no-replace save.
        self.blocks.clear()
        self.result.update(done=0, reused=0)
        return False

    def work(self):
        total = self.file["size"]
        count = (total + self.unit-1)//self.unit
        pos = 0
        if not self.folder.is_dir():
            raise OSError
        if self.record and self.reuse_existing(total):
            return
        if self.verify_only:
            self.result.update(status="Not enough space", speed=0)
            return
        with self.open_part() as out:
            if self.record and self.verify_partial(out, total) is False:
                return
            if self.cancelled:
                return
            previous = self.result["done"]
            out.truncate(previous)
            if shutil.disk_usage(self.folder).free < total-previous:
                self.result.update(status="Not enough space")
                return
            start = time.monotonic()
            elapsed = 0
            while not self.cancelled and len(self.blocks) < count:
                if self.wait_paused():
                    return
                while pos in self.blocks:
                    pos += 1
                with self.lock:
                    # Even a seek to the end must wait for the container header.
                    i = 0
                    if self.blocks:
                        i = self.priority if self.priority is not None and self.priority not in self.blocks else pos
                        self.priority = None
                try:
                    began = time.monotonic()
                    status, payload = self.request(i, pos, count)
                    if self.window == 1 and not self.pending:
                        # An empty pipeline gives an unbiased block round trip.
                        # Avoid growing further on slow links or after errors.
                        elapsed = time.monotonic()-began
                        self.fast = .045 <= elapsed <= .5 and not self.result.get("retries")
                    if self.cancelled:
                        return
                    if status in (404, 409, 410, 416):
                        self.result.update(status="Share ended or changed", speed=0)
                        return
                    if status != 200:
                        raise OSError
                    data = memoryview(payload)[32:]
                    if len(data) != min(self.unit, total-i*self.unit) or not hmac.compare_digest(
                            hashlib.sha256(data).digest(), payload[:32]):
                        self.result.update(status="Integrity check failed", speed=0)
                        return
                    if i == 0 and not media_header(self.file["name"], payload[32:32+4096], total):
                        self.result.update(status="Invalid media header", speed=0)
                        return
                except (OSError, http.client.HTTPException):
                    if self.block_stream:
                        # A reset, a host-side revocation or a changed file:
                        # ask for exactly the first missing block on the normal path.
                        self.close_stream()
                        self.burst = False
                        continue
                    self.retry()
                    continue
                # Validate block zero before allowing any other block onto the wire.
                if self.burst and (self.service.rate.limit or self.service.playback_active and (
                        (self.service.latency or 0) >= 800 or elapsed > .8)):
                    self.close_stream()
                    self.burst = False
                if self.burst:
                    # One in-flight stream, no speculative connections per block.
                    self.window = 1
                elif self.mode in ("Save", "Download first") and not self.service.rate.limit:
                    # Reopen the negotiated window after a clean run on a
                    # high-latency route. Room downloads share the bounded
                    # pool. Decoder reads still use their smaller seek window.
                    self.clean_blocks += 1
                    rtt = self.service.latency
                    if (self.clean_blocks >= 12 and not self.fast and rtt is not None
                            and 40 <= rtt < 1200 and not self.service.playback_active
                            and self.result["speed"] * 2 * rtt >= (SHARE_WINDOW - 2) * self.unit * 1000):
                        self.fast = True
                        elapsed = min(elapsed, .5)
                    ceiling = self.service.window if self.fast else SHARE_WINDOW
                    if self.service.route == "Relayed":
                        ceiling = self.relay_ceiling(ceiling, elapsed)
                    if self.service.playback_active:
                        ceiling = min(ceiling, 2 if self.service.standalone else 4)
                    if not self.service.standalone:
                        # Apply backpressure after a timeout or slow first block.
                        if self.result.get("retries") and self.clean_blocks < 8:
                            ceiling = min(ceiling, 3)
                        elif elapsed > .7:
                            ceiling = min(ceiling, 4)
                    # Avoid multiple startup rounds when the probe confirms a
                    # high-latency path. Never exceed the negotiated budget.
                    rtt = self.service.latency
                    if i == 0 and self.fast and (rtt >= 40 if rtt is not None else elapsed <= .25):
                        self.window = ceiling
                    else:
                        self.window = min(ceiling, self.window + 3)
                    # Overlap the next round trip with the sequential disk
                    # write. Keep the same shared worker and block limits.
                    if self.window > 1 and not self.paused and not self.cancelled:
                        self.prefetch(i+1, count)
                else:
                    self.window = min(4, self.window + 1)
                self.service.rate.charge(len(data), lambda: self.cancelled)
                if self.wait_paused():
                    return
                out.seek(i*self.unit)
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
                        try:
                            os.link(self.temp, dest)
                            self.temp.unlink()
                        except OSError as err:
                            if err.errno not in (errno.EPERM, errno.EOPNOTSUPP, errno.EXDEV):
                                raise
                            fd = os.open(dest, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
                            os.close(fd)
                            try:
                                os.replace(self.temp, dest)
                            except OSError:
                                try:
                                    dest.unlink()
                                except OSError:
                                    pass
                                raise
                    self.forget()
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
        except CancelledError:
            if not self.cancelled:
                raise
        except OSError:
            self.result.update(status="Cannot save file", speed=0)
        finally:
            self.close_stream()
            for future in self.pending.values():
                future.cancel()
            self.pending.clear()
            if not self.cancelled and self.result["status"] in ("Cannot save file", "Not enough space", "Share ended or changed"):
                self.keep = True
            if self.cancelled or self.result["status"] != "Complete":
                self.clean()

    def clean(self):
        if self.temp:
            try:
                if self.record and self.keep and self.temp.stat().st_size >= BLOCK:
                    return
                self.forget()
                self.temp.unlink(missing_ok=True)
            except OSError:
                pass

    def cancel(self, keep=False):
        self.keep = keep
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
            block = start//self.unit
            with self.lock:
                while block not in self.blocks:
                    if self.cancelled or self.thread.done():
                        return
                    self.priority = block
                    self.lock.wait(.25)
            with Path(self.result.get("path") or self.temp).open("rb") as file:
                file.seek(start)
                data = file.read(min(end-start+1, self.unit-start%self.unit))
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
        self.route_file = status.with_suffix(".route")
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
        self.resume = False
        self.window = SHARE_WINDOW
        self.route = None
        self.blocked = {}
        self.latency = None
        self.room_blocks = False
        self.burst = False
        self.last_check = None
        self.destination = None
        self.free = None
        self.space_due = 0
        self.playback_active = False
        self.tile_support = False
        self.visible = []
        self.tile_cache = {}
        self.tile_dir = None
        self.attempts = {}
        self.ended = False
        self.restart_at = 0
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
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5 if ident in ("ping", "tiles", "list") else 20)
        self.local.conn = None
        with self.connection_lock:
            self.connections.discard(conn)
        try:
            began = time.monotonic()
            conn.request("GET", f"/share/{self.token}/{self.listener}/{ident}/{block}")
            result = conn.getresponse()
            data = result.read(limit+1)
            if len(data) > limit or result.length:
                raise OSError
            if result.status == 200:
                self.last_contact = time.monotonic()
                if ident in ("ping", "list"):
                    self.latency = round(1000*(self.last_contact-began))
                # A relay can take longer to deliver a response than the
                # sender's keep-alive timeout. Don't reuse an expired tunnel.
                if not control and not result.will_close and self.last_contact-began < 4:
                    with self.connection_lock:
                        if not self.stop.is_set():
                            self.connections.add(conn)
                            self.local.conn = conn
            return result.status, data
        finally:
            if self.local.conn is None:
                conn.close()

    def active_save(self):
        return self.standalone and self.resume and any(
            j.mode == "Save" and not j.paused and not j.cancelled and not j.thread.done()
            for j in self.jobs.values())

    def restart_transport(self):
        # Retry only the original authenticated listener, in memory. Never
        # renew a revoked offer or persist a room key with partial files.
        now = time.monotonic()
        if (self.ended or self.message != "Reconnecting" or now < self.restart_at
                or not 15 <= now-self.last_contact < 90 or not self.active_save()):
            return False
        self.restart_at = now+30
        return True

    def disconnected(self, message):
        self.message = message
        self.files = {}
        self.ended = True
        for job in self.jobs.values():
            if job.result["status"] != "Complete":
                job.cancel(keep=True)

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
                    self.burst = flags.get("burst") == 1
                    self.room_blocks = flags.get("room_block") == ROOM_BLOCK
                    self.heartbeat = self.standalone and flags.get("heartbeat") is True
                    self.resume = self.heartbeat and flags.get("resume") is True
                    self.window = FAST_WINDOW if self.resume and flags.get("window") == FAST_WINDOW else SHARE_WINDOW
                    self.mark_partials()
                    self.tile_support = self.heartbeat and flags.get("tiles") is True
                self.message = "Connected" if self.files else "No originals shared"
        except (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, RecursionError):
            if self.standalone and time.monotonic()-self.last_contact >= (90 if self.active_save() else 25):
                return self.disconnected("Sender unreachable")
            self.message = "Reconnecting"

    def mark_partials(self):
        if not self.resume:
            return
        # Check the local index once per offer or destination, never per poll.
        folder = Path(self.destination) if self.destination else None
        for item in self.files.values():
            item.pop("partial", None)
        if not folder or not self.files:
            return
        try:
            root = folder.resolve()
            directory = checkpoint(root, next(iter(self.files.values()))).parent
            if not directory.is_dir():
                return
            records = {p.name for p in directory.glob("*.json")}
            for item in self.files.values():
                record = checkpoint(root, item)
                if record.name in records:
                    saved = previous_part(root, record, item["size"])
                    if saved and saved[1].st_size >= BLOCK:
                        item["partial"] = True
        except (OSError, RuntimeError):
            return

    def check_space(self, requests):
        # Check the entire new selection before scheduling any of its files.
        # Include the outstanding writes of running jobs on the same volume.
        volumes, devices = {}, {}
        for ident, opts in requests.items():
            if ident in self.jobs or ident in self.blocked or ident not in self.files:
                continue
            folder, file = Path(opts["folder"]), self.files[ident]
            try:
                if folder not in devices:
                    devices[folder] = folder.stat().st_dev
                device = devices[folder]
                if device not in volumes:
                    free = shutil.disk_usage(folder).free
                    pending = sum(j.file["size"]-j.result["done"] for j in self.jobs.values()
                                  if not j.thread.done() and j.folder.stat().st_dev == device)
                    volumes[device] = [max(0, free-pending), 0, []]
                group = volumes[device]
                saved = self.resume and opts.get("mode", "Save") == "Save" and previous_part(
                    folder, checkpoint(folder.resolve(), file), file["size"])
                group[1] += file["size"] - (saved[1].st_size//BLOCK*BLOCK if saved else 0)
                group[2].append(ident)
            except OSError:
                self.blocked[ident] = dict(file, status="Cannot save file", done=0, speed=0)
        verify_only = set()
        for free, required, ids in volumes.values():
            if required > free:
                for ident in ids:
                    item, opts = self.files[ident], requests[ident]
                    # No room for this batch. Allow only read-only comparisons
                    # against existing originals, never partial batch writes.
                    if self.resume and opts.get("mode", "Save") == "Save":
                        path = Path(opts["folder"]) / item["name"]
                        try:
                            if path.is_file() and not linked(path) and path.stat().st_size == item["size"]:
                                verify_only.add(ident)
                                continue
                        except OSError:
                            pass
                    self.blocked[ident] = dict(item, status="Not enough space",
                                               free=free, required=required, done=0, speed=0)
        return verify_only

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
        self.playback_active = config.get("playback_active") is True
        if config.get("destination") != self.destination:
            self.destination = config.get("destination")
            self.space_due = 0
            self.free = None
            self.mark_partials()
        self.visible = [i for i in (config.get("visible") or [])[:MAX_TILES]
                        if type(i) is int and 1 <= i <= len(self.files)]
        if config.get("key"):
            self.token = config["key"]
        requests = config.get("jobs") or {}
        for ident, job in list(self.jobs.items()):
            opts = requests.get(ident)
            retry = (opts and opts.get("retry") != job.attempt and job.thread.done()
                     and job.result["status"] in ("Cannot save file", "Not enough space"))
            if ident not in requests or retry:
                job.cancel(keep=bool(retry))
                job.file.pop("partial", None)
                del self.jobs[ident]
        if config.get("check") != self.last_check:
            self.blocked.clear()
            self.last_check = config.get("check")
        for key in self.blocked.keys()-requests.keys():
            del self.blocked[key]
        verify_only = self.check_space(requests)
        for ident, opts in requests.items():
            if ident in self.blocked:
                continue
            if ident in self.files and ident not in self.jobs:
                mode = opts.get("mode", "Save")
                if mode != "Save" and not self.player:
                    self.player = ThreadingHTTPServer(("127.0.0.1", 0), LocalPlayer)
                    self.player.service = self
                    threading.Thread(target=self.player.serve_forever, daemon=True).start()
                if self.fetchers is None:
                    # A single worker budget across all files in this session.
                    self.fetchers = ThreadPoolExecutor(max_workers=self.window if self.standalone else SHARE_WINDOW)
                self.jobs[ident] = Download(self, self.files[ident], opts["folder"], mode, ident in verify_only)
                self.jobs[ident].attempt = opts.get("retry")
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
            return dict(message=self.message, route=self.route if active == 1 else None, invite=self.invite, recipients=active, wanted=sorted(wanted)[:MAX_TILES],
                        sent=s.sent, count=len(s.sources), speed=self.speed, remaining=remaining)
        now = time.monotonic()
        if self.destination and now >= self.space_due:
            self.space_due = now + 5
            try:
                self.free = shutil.disk_usage(self.destination).free
            except OSError:
                self.free = None
        results = list(self.blocked.values())
        for job in self.jobs.values():
            row = job.result.copy()
            row["window"] = job.window
            if job.file.get("cover"):
                row["cover"] = job.file["cover"]
            if self.player and (row["status"] == "Complete" or
                    job.mode == "Original quality" and row["status"] == "Downloading"):
                if job.mode in ("Original quality", "Download first"):
                    row["url"] = f"http://127.0.0.1:{self.player.server_port}/{job.key}"+Path(job.file["name"]).suffix
            results.append(row)
        return dict(message=self.message, route=self.route, latency=self.latency, limit=self.rate.limit, free=self.free,
                    resume=self.resume, ended=self.ended, files=[item.copy() for item in self.files.values()], track=self.track, current=self.current, jobs=results)

    def run(self):
        self.selection = None
        last, refresh, previous, last_route = None, 0, None, None
        while not self.stop.wait(.25):
            try:
                # Room diagnostics should not require a sharing manifest.
                if self.route != last_route:
                    route = self.route
                    try:
                        self.route_file.write_text(route or "", encoding="ascii")
                        last_route = route
                    except OSError:
                        pass
                if not self.config.exists():
                    continue
                raw = self.config.read_bytes()
                if last != raw and not self.ended:
                    self.update(json.loads(raw))
                    last = raw
                if not self.library and not self.ended and time.monotonic() >= refresh:
                    self.refresh()
                    refresh = time.monotonic()+(1.5 if self.heartbeat else 5)
                # Rows are flat snapshots. Skip serializing unchanged offers,
                # including idle folders with thousands of file names.
                state = self.snapshot()
                if previous != state and not self.stop.is_set():
                    data = json.dumps(state, ensure_ascii=True, separators=(",", ":"))
                    temp = self.progress.with_suffix(".pending")
                    temp.write_text(data, encoding="ascii")
                    os.replace(temp, self.progress)
                    previous = state
            except (OSError, TypeError, ValueError, KeyError):
                previous = None
                self.message = "Check selected files or folder"
                try:
                    self.progress.write_text(json.dumps(dict(message=self.message)), encoding="ascii")
                except OSError:
                    pass

    def close(self):
        for job in list(self.jobs.values()):
            job.cancel(keep=True)
        self.stop.set()
        self.thread.join(timeout=.6)
        if self.library:
            self.library.sources = {}
        for job in list(self.jobs.values()):
            job.cancel(keep=True)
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
        for file in (self.route_file, self.progress, self.config, self.progress.with_suffix(".pending")):
            file.unlink(missing_ok=True)
