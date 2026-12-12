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
MAX_FILES = 1000
MAX_SIZE = 2 ** 40


def safe_name(name):
    if not isinstance(name, str) or not 1 <= len(name) <= 220 or name.startswith("."):
        return False
    if re.search(r'[/\\<>:"|?*\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]', name):
        return False
    if re.fullmatch(r"(?i:con|prn|aux|nul|(?:com|lpt)[0-9¹²³])", name.split(".")[0].rstrip()):
        return False
    return name.rpartition(".")[1] and name.rpartition(".")[2].lower() in MEDIA


def publish(paths, folder=False):
    sources = {}
    for item in paths:
        path = Path(item)
        if folder and path.is_dir():
            candidates = (Path(root) / name for root, dirs, names in os.walk(path)
                          for name in sorted(names))
        else:
            candidates = [path]
        for file in candidates:
            if not safe_name(file.name) or file.is_symlink() or not file.is_file():
                continue
            if folder and not file.resolve().is_relative_to(path.resolve()):
                continue
            info = file.stat()
            if not 0 < info.st_size <= MAX_SIZE:
                continue
            if len(sources) >= MAX_FILES:
                raise ValueError("Too many files")
            sources[secrets.token_hex(12)] = (file.resolve(), info)
    return sources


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


class Library:
    def __init__(self):
        self.key = secrets.token_urlsafe(16)
        self.sources = {}
        self.track = 0
        self.current = 1
        self.visitors = {}
        self.sent = 0
        self.rate = Rate()
        self.guard = threading.Lock()
        self.slots = threading.BoundedSemaphore(6)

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
            self.visitors[visitor] = time.monotonic()
        sources = self.sources
        if ident == "list" and block == "0":
            return 200, {"track": self.track, "current": self.current, "files": [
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
                data = file.read(BLOCK)
                if not unchanged(st, os.fstat(file.fileno())) or len(data) != min(BLOCK, st.st_size-offset):
                    return 409, {}
            self.rate.charge(len(data), lambda: sources is not self.sources)
            if self.sources is not sources:
                return 404, {}
            with self.guard:
                self.sent += len(data)
            return 200, hashlib.sha256(data).digest()+data, "application/octet-stream"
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
        self.result = dict(file, status="Queued", done=0, speed=0, mode=mode)
        self.temp = None
        self.lock = threading.Condition()
        self.key = secrets.token_hex(20)
        self.thread = service.pool.submit(self.run)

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
                    i = self.priority if self.priority is not None and self.priority not in self.blocks else pos
                    self.priority = None
                try:
                    status, payload = self.service.get(self.file["id"], i, BLOCK+32)
                    if status in (404, 409, 416):
                        self.result.update(status="Share ended or changed", speed=0)
                        return
                    if status != 200:
                        raise OSError
                    data = payload[32:]
                    if len(data) != min(BLOCK, total-i*BLOCK) or not hmac.compare_digest(
                            hashlib.sha256(data).digest(), payload[:32]):
                        self.result.update(status="Integrity check failed", speed=0)
                        return
                except (OSError, http.client.HTTPException):
                    self.result.update(status="Reconnecting", speed=0)
                    time.sleep(1)
                    continue
                self.service.rate.charge(len(data), lambda: self.cancelled)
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
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        try:
            conn.request("GET", f"/share/{self.token}/{self.listener}/{ident}/{block}")
            result = conn.getresponse()
            data = result.read(limit+1)
            if len(data) > limit:
                raise OSError
            return result.status, data
        finally:
            conn.close()

    def refresh(self):
        try:
            status, data = self.get("list", 0, 2_000_000)
            if status == 404:
                self.files = {}
                self.message = "No originals shared"
            elif status != 200:
                raise OSError
            else:
                self.files, self.track, self.current = manifest(data)
                self.message = "Connected" if self.files else "No originals shared"
        except (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, RecursionError):
            self.message = "Reconnecting"

    def update(self, config):
        limit = max(0, min(int(config.get("limit", 0)), 1048576))*1024
        if self.library:
            self.library.rate.limit = limit
            if config.get("key"):
                self.library.key = config["key"]
            paths = config.get("paths") or []
            self.library.track = config.get("track", 0)
            self.library.current = config.get("current", 1)
            if self.selection != paths:
                self.library.sources = {}
                self.library.sources = publish(paths, config.get("folder"))
                self.selection = paths
            self.message = "Sharing" if self.library.sources else "No files shared"
            return
        self.rate.limit = limit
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
                self.jobs[ident] = Download(self, self.files[ident], opts["folder"], mode)
            if ident in self.jobs:
                self.jobs[ident].paused = opts.get("paused", False)

    def snapshot(self):
        if self.library:
            s = self.library
            with s.guard:
                active = sum(time.monotonic()-v < 30 for v in s.visitors.values())
            return dict(message=self.message, invite=self.invite, recipients=active,
                        sent=s.sent, count=len(s.sources))
        results = []
        for job in self.jobs.values():
            row = job.result.copy()
            if self.player and (row["status"] == "Complete" or
                    job.mode == "Original quality" and row["status"] == "Downloading"):
                if job.mode in ("Original quality", "Download first"):
                    row["url"] = f"http://127.0.0.1:{self.player.server_port}/{job.key}"+Path(job.file["name"]).suffix
            results.append(row)
        return dict(message=self.message, files=list(self.files.values()), track=self.track, current=self.current, jobs=results)

    def run(self):
        self.selection = None
        last, refresh, previous = None, 0, None
        while not self.stop.wait(.25):
            try:
                if not self.config.exists():
                    continue
                raw = self.config.read_bytes()
                if last != raw:
                    self.update(json.loads(raw))
                    last = raw
                if not self.library and time.monotonic() >= refresh:
                    self.refresh()
                    refresh = time.monotonic()+5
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
        if self.player:
            self.player.shutdown()
            self.player.server_close()
        for file in (self.progress, self.config, self.progress.with_suffix(".pending")):
            file.unlink(missing_ok=True)
