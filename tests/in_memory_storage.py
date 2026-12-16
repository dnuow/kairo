"""Shared in-memory storage layer for KAIRO desktop Python tests.

Provides:
- InMemoryStorage: generation-checked JSON store mirroring storage.lua (.bak recovery,
  stale-writer rejection, virtual open(), zero disk I/O).
- InMemoryWebDavFS + start_in_memory_webdav: zero-disk virtual WebDAV + HTTP Range server.
"""
from __future__ import annotations

from contextlib import contextmanager
import html
import io
import json
import re
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote, urlsplit


class StaleGenerationError(RuntimeError):
    """Raised when a session attempts to overwrite a newer committed generation."""


class InMemoryStorage:
    """Thread-safe in-memory storage backing store with multi-session generation tracking."""

    def __init__(self, initial: dict[str, bytes | str | dict] | None = None):
        self._lock = threading.Lock()
        self._files: dict[str, bytes] = {}
        self.write_count = 0
        self.fail_writes = False
        if initial:
            for key, val in initial.items():
                self._files[key] = self._to_bytes(val)

    @staticmethod
    def _to_bytes(val: bytes | str | dict | list) -> bytes:
        if isinstance(val, bytes):
            return val
        if isinstance(val, str):
            return val.encode("utf-8")
        return json.dumps(val, sort_keys=True, ensure_ascii=False).encode("utf-8")

    @staticmethod
    def _parse_json(raw: bytes | None):
        if raw is None:
            return None
        try:
            obj = json.loads(raw.decode("utf-8"))
            return obj if isinstance(obj, (dict, list)) else None
        except (ValueError, UnicodeDecodeError):
            return None

    def session(self) -> "InMemorySession":
        return InMemorySession(self)

    def read_bytes(self, path: str) -> bytes | None:
        with self._lock:
            return self._files.get(path)

    def write_bytes(self, path: str, data: bytes) -> None:
        with self._lock:
            if self.fail_writes:
                raise OSError("Simulated in-memory write failure")
            self._files[path] = bytes(data)
            self.write_count += 1

    def remove(self, path: str) -> bool:
        with self._lock:
            return self._files.pop(path, None) is not None

    def exists(self, path: str) -> bool:
        with self._lock:
            return path in self._files

    def snapshot(self) -> dict[str, bytes]:
        with self._lock:
            return dict(self._files)

    @contextmanager
    def open(self, path: str, mode: str = "r", encoding: str = "utf-8"):
        binary = "b" in mode
        if "w" in mode:
            buf = io.BytesIO() if binary else io.StringIO()
            yield buf
            raw = buf.getvalue() if binary else buf.getvalue().encode(encoding)
            self.write_bytes(path, raw)
        else:
            raw = self.read_bytes(path)
            if raw is None:
                raise FileNotFoundError(path)
            buf = io.BytesIO(raw) if binary else io.StringIO(raw.decode(encoding))
            yield buf


class InMemorySession:
    """Single player context attached to an InMemoryStorage with generation checks."""

    def __init__(self, store: InMemoryStorage):
        self.store = store
        self._gen: dict[str, bytes | None] = {}
        self._verified: dict[str, bool] = {}

    def read_json(self, path: str) -> dict | list:
        with self.store._lock:
            raw = self.store._files.get(path)
            parsed = self.store._parse_json(raw)
            if path not in self._gen:
                self._gen[path] = raw
                self._verified[path] = parsed is not None
            if parsed is not None:
                return json.loads(json.dumps(parsed))
            bak = self.store._parse_json(self.store._files.get(path + ".bak"))
            return json.loads(json.dumps(bak)) if bak is not None else {}

    def write_json(self, path: str, data: dict | list) -> bool:
        encoded = self.store._to_bytes(data)
        with self.store._lock:
            self.store.write_count += 1
            if self.store.fail_writes:
                return False
            raw = self.store._files.get(path)
            if raw == encoded and (path not in self._gen or self._gen[path] == raw):
                self._gen[path] = encoded
                self._verified[path] = True
                return True
            if path in self._gen and self._gen[path] != raw:
                return False
            backup_current = raw is not None and (
                self._verified.get(path, False) or self.store._parse_json(raw) is not None
            )
            if raw is not None and not backup_current and self.store._parse_json(self.store._files.get(path + ".bak")) is None:
                return False
            if backup_current and raw is not None:
                self.store._files[path + ".bak"] = raw
            self.store._files[path] = encoded
            self._gen[path] = encoded
            self._verified[path] = True
            return True


class InMemoryWebDavFS:
    """Pure in-memory directory tree for WebDAV + HTTP Range tests."""

    def __init__(self, tree: dict):
        self.tree = tree

    def lookup(self, raw_path: str):
        clean = unquote(urlsplit(raw_path).path)
        parts = [p for p in clean.split("/") if p]
        if any(p in (".", "..") for p in parts):
            return None, parts
        node = self.tree
        for part in parts:
            if not isinstance(node, dict) or part not in node:
                return None, parts
            node = node[part]
        return node, parts


@contextmanager
def in_memory_webdav_server(tree: dict):
    fs = InMemoryWebDavFS(tree)

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *_):
            pass

        def do_OPTIONS(self):
            self.send_response(200)
            self.send_header("DAV", "1")
            self.send_header("Allow", "OPTIONS, GET, HEAD, PROPFIND")
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_PROPFIND(self):
            node, parts = fs.lookup(self.path)
            if node is None:
                self.send_error(404)
                return
            depth = (self.headers.get("Depth") or "1").strip()
            base_href = "/" + "/".join(quote(p, safe="") for p in parts) + ("/" if isinstance(node, dict) and parts else "")
            if not parts:
                base_href = "/"
            rows = [(base_href, parts[-1] if parts else "Library", isinstance(node, dict), 0 if isinstance(node, dict) else len(node))]
            if isinstance(node, dict) and depth != "0":
                for name, child in sorted(node.items()):
                    is_dir = isinstance(child, dict)
                    href = base_href.rstrip("/") + "/" + quote(name, safe="") + ("/" if is_dir else "")
                    rows.append((href, name, is_dir, 0 if is_dir else len(child)))
            chunks = ['<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">']
            for href, name, is_dir, size in rows:
                rtype = "<D:collection/>" if is_dir else ""
                clen = "" if is_dir else f"<D:getcontentlength>{size}</D:getcontentlength>"
                chunks.append(
                    f"<D:response><D:href>{html.escape(href)}</D:href><D:propstat><D:prop>"
                    f"<D:displayname>{html.escape(name)}</D:displayname><D:resourcetype>{rtype}</D:resourcetype>{clen}"
                    f"</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
                )
            chunks.append("</D:multistatus>")
            body = "".join(chunks).encode("utf-8")
            self.send_response(207, "Multi-Status")
            self.send_header("Content-Type", "application/xml; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_HEAD(self):
            self._serve(head_only=True)

        def do_GET(self):
            self._serve(head_only=False)

        def _serve(self, head_only: bool):
            node, _ = fs.lookup(self.path)
            if node is None or isinstance(node, dict):
                self.send_error(404)
                return
            size = len(node)
            rng = self.headers.get("Range")
            start, end, status = 0, size - 1, 200
            if rng:
                m = re.fullmatch(r"bytes=(\d*)-(\d*)", rng.strip())
                if m and (m.group(1) or m.group(2)):
                    start = int(m.group(1)) if m.group(1) else max(0, size - int(m.group(2)))
                    end = min(int(m.group(2)), size - 1) if (m.group(1) and m.group(2)) else size - 1
                    if 0 <= start <= end < size:
                        status = 206
                    else:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{size}")
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return
            chunk = node[start:end + 1]
            self.send_response(status)
            self.send_header("Accept-Ranges", "bytes")
            if status == 206:
                self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            self.send_header("Content-Length", str(len(chunk)))
            self.end_headers()
            if not head_only:
                self.wfile.write(chunk)

    srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=srv.serve_forever, daemon=True)
    thread.start()
    try:
        yield srv.server_port
    finally:
        srv.shutdown()
        srv.server_close()
        thread.join(timeout=2)
