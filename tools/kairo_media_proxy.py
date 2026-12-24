"""Keep one authenticated media session behind an opaque loopback address."""
from __future__ import annotations

from collections import OrderedDict
from dataclasses import dataclass
from http.client import HTTPException
from http.cookiejar import Cookie, CookieJar
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
import re
import secrets
import signal
import threading
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urljoin, urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, ProxyHandler as UrllibProxyHandler, Request, build_opener

if __package__:
    from .kairo_media_servers import AUTH_ERROR, AUTH_HTTP_STATUSES, Client, MediaError, _media_tls_context, handle_request, http_url, media_opener, origin
else:
    from kairo_media_servers import AUTH_ERROR, AUTH_HTTP_STATUSES, Client, MediaError, _media_tls_context, handle_request, http_url, media_opener, origin


MAX_MANIFEST = 8 * 1024 * 1024
MAX_ROUTES = 8192
MAX_ROUTE_BYTES = 4 * 1024 * 1024
MAX_DEPTH = 8
MAX_CONNECTIONS = 16
INSPECT_MAX = 512 * 1024
CHUNK = 64 * 1024
TIMEOUT = 15
REDIRECTS = {301, 302, 303, 307, 308}
EXPIRED = {401, 403, 410}
MANIFEST_TYPES = {"application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl"}
URI_ATTRIBUTE = re.compile(r'(?P<name>\b[A-Z0-9-]*URI\s*=\s*)"(?P<uri>[^"\r\n]*)"', re.I)
SAFE_ERROR = "The media server could not provide this stream. Refresh the server and try again."


class ProxyError(Exception):
    def __init__(self, status=502, message=None):
        self.status = status
        self.message = message


def _safe_tls_message(error):
    return isinstance(error, str) and (
        "TLS " in error
        or error.startswith("Cannot read the CA certificates")
        or error.startswith("Windows certificate support is missing")
    )


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


@dataclass
class Route:
    url: str
    parent: str | None = None
    depth: int = 0
    manifest: bool = False


def safe_metadata(result):
    def label(value):
        return value if isinstance(value, str) and value.strip() and len(value) <= 1024 and "://" not in value and not any(ord(c) < 32 or ord(c) == 127 for c in value) else None
    data = {"title": label(result.get("title")) or "Media server item", "kind": "audio" if result.get("kind") == "audio" else "video"}
    for key in ("artist", "album"):
        if label(result.get(key)):
            data[key] = result[key]
    length = result.get("duration")
    if isinstance(length, (int, float)) and math.isfinite(length) and 0 <= length < 1e18:
        data["duration"] = length
    cover = result.get("cover")
    if isinstance(cover, str) and re.fullmatch(r"[A-Za-z0-9_-]{1,16384}", cover):
        data["cover"] = cover
    for key in ("track", "disc"):
        if isinstance(result.get(key), int) and 0 < result[key] <= 9999:
            data[key] = result[key]
    return data


def stream_headers(value):
    if not isinstance(value, dict) or len(value) > 32:
        raise ProxyError()
    output = {}
    excluded = {"host", "connection", "content-length", "transfer-encoding", "proxy-authorization", "proxy-connection", "upgrade", "range", "if-range", "accept-encoding"}
    for name, item in value.items():
        if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9!#$%&'*+.^_`|~-]{1,100}", name) or name.lower() in excluded:
            raise ProxyError()
        if not isinstance(item, str) or len(item) > 8192 or any(ord(c) < 32 or ord(c) == 127 for c in item):
            raise ProxyError()
        if name.lower() in {key.lower() for key in output}:
            raise ProxyError()
        output[name] = item
    if sum(len(key) + len(item) for key, item in output.items()) > 16384:
        raise ProxyError()
    return output


def stream_cookies(value, target):
    """Keep the active extractor's cookie scope when a preview uses the proxy."""
    jar = CookieJar()
    if value is None or value == "":
        return jar
    if not isinstance(value, str) or len(value) > 16384 or len(value.splitlines()) > 64:
        raise ProxyError()
    host = urlsplit(target).hostname.lower()
    for line in value.splitlines():
        if not line.strip():
            continue
        if any(ord(c) < 32 or ord(c) == 127 for c in line):
            raise ProxyError()
        try:
            parsed = SimpleCookie(line)
        except CookieError:
            raise ProxyError() from None
        if len(parsed) != 1:
            raise ProxyError()
        name, morsel = next(iter(parsed.items()))
        domain = morsel["domain"].lower() or host
        domain_host = domain.lstrip(".")
        if not domain_host or not (host == domain_host or host.endswith("." + domain_host)):
            raise ProxyError()
        cookie_path = morsel["path"] or "/"
        if not cookie_path.startswith("/"):
            raise ProxyError()
        expires = None
        if morsel["max-age"]:
            try:
                expires = int(time.time()) + int(morsel["max-age"])
            except ValueError:
                raise ProxyError() from None
        elif morsel["expires"]:
            from email.utils import parsedate_to_datetime
            try:
                expires = int(parsedate_to_datetime(morsel["expires"]).timestamp())
            except (ValueError, TypeError, OverflowError, AttributeError):
                raise ProxyError() from None
        jar.set_cookie(Cookie(0, name, morsel.coded_value, None, False, domain,
                              bool(morsel["domain"]), domain.startswith("."), cookie_path,
                              bool(morsel["path"]), bool(morsel["secure"]), expires,
                              expires is None, None, None, {}, False))
    return jar


def session_source(request):
    """Validate an in-memory web input; nothing is added to saved connections."""
    target = http_url(request.get("url"))
    headers = stream_headers(request.get("headers", {}))
    cookies = request.get("cookies", "")
    stream_cookies(cookies, target)
    proxy = request.get("proxy")
    if proxy is not None:
        proxy = http_url(proxy)
    return {"ok": True, "url": target, "headers": headers, "cookies": cookies,
            "proxy": proxy, "title": "Web preview", "kind": "video"}


class MediaProxy:
    def __init__(self, resolver):
        self.resolver = resolver
        self.lock = threading.RLock()
        self.refresh_lock = threading.Lock()
        self.routes = OrderedDict()
        self.route_keys = {}
        self.route_bytes = 0
        self.generation = 0
        self.token = secrets.token_urlsafe(24)
        self.server = None
        self.thread = None
        self.refresh()

    def refresh(self):
        result = self.resolver()
        if isinstance(result, dict) and result.get("ok") is False:
            status = result.get("http_status")
            if type(status) is int and status in AUTH_HTTP_STATUSES:
                raise ProxyError(status)
            error = result.get("error")
            if _safe_tls_message(error):
                raise ProxyError(502, error)
        if not isinstance(result, dict) or result.get("ok") is not True:
            raise ProxyError()
        target = http_url(result.get("url"))
        headers = stream_headers(result.get("headers", {}))
        cookies = stream_cookies(result.get("cookies"), target)
        upstream_proxy = result.get("proxy")
        if upstream_proxy is not None:
            upstream_proxy = http_url(upstream_proxy)
        with self.lock:
            old = self.routes.get("root")
            self.route_bytes += len(target) - (len(old.url) if old else 0)
            self.routes["root"] = Route(target, manifest=bool(old and old.manifest))
            self.auth_origin = origin(target)
            self.headers = headers
            self.cookies = cookies
            self.upstream_proxy = upstream_proxy
            self.metadata = safe_metadata(result)
            self.generation += 1

    @property
    def url(self):
        return self.route_url("root")

    def route_url(self, identifier):
        return "http://127.0.0.1:%d/%s/%s" % (self.server.server_port, self.token, identifier)

    def start(self):
        self.server = ProxyServer(("127.0.0.1", 0), self)
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.1}, daemon=True)
        self.thread.start()
        return self

    def close(self):
        if self.server:
            self.server.shutdown()
            self.server.server_close()
            self.server = None
        if self.thread:
            self.thread.join(timeout=2)
            self.thread = None

    def __enter__(self):
        return self.start()

    def __exit__(self, *args):
        self.close()

    def route(self, identifier):
        with self.lock:
            found = self.routes.get(identifier)
            if found is None:
                raise ProxyError(404)
            self.routes.move_to_end(identifier)
            return Route(found.url, found.parent, found.depth, found.manifest)

    def register(self, target, parent=None, manifest=False, protected=None):
        target = http_url(target)
        protected = protected if protected is not None else set()
        identity = Client.http_identity(target)
        key = (parent, identity)
        with self.lock:
            depth = self.routes[parent].depth + 1 if parent in self.routes else 0
            if depth > MAX_DEPTH:
                raise ProxyError()
            ancestor = parent
            while ancestor in self.routes:
                previous = self.routes[ancestor]
                if Client.http_identity(previous.url) == identity:
                    raise ProxyError()
                ancestor = previous.parent
            identifier = self.route_keys.get(key)
            if identifier in self.routes:
                entry = self.routes[identifier]
                extra = len(target) - len(entry.url)
            else:
                identifier = secrets.token_urlsafe(18)
                extra = len(target)
            while len(self.routes) + (identifier not in self.routes) > MAX_ROUTES or self.route_bytes + extra > MAX_ROUTE_BYTES:
                evict = next((value for value, route in self.routes.items()
                              if value not in protected and value not in {"root", identifier, parent} and not route.manifest), None)
                if evict is None:
                    raise ProxyError()
                removed = self.routes.pop(evict)
                self.route_bytes -= len(removed.url)
                self.route_keys.pop((removed.parent, Client.http_identity(removed.url)), None)
            self.route_bytes += extra
            self.routes[identifier] = Route(target, parent, depth, manifest or bool(identifier in self.routes and self.routes[identifier].manifest))
            self.routes.move_to_end(identifier)
            self.route_keys[key] = identifier
            protected.add(identifier)
            return identifier

    def upstream(self, target, method="GET", transport=None, deadline=None):
        target = http_url(target)
        with self.lock:
            credential_origin, saved = self.auth_origin, dict(self.headers)
            cookies, upstream_proxy = self.cookies, self.upstream_proxy
        credentials = origin(target) == credential_origin
        visited = set()
        base_handlers = [NoRedirect()]
        if upstream_proxy is not None:
            base_handlers.append(UrllibProxyHandler({"http": upstream_proxy, "https": upstream_proxy}))
        for attempt in range(6):
            timeout = TIMEOUT if deadline is None else min(5, deadline - time.monotonic())
            if timeout <= 0:
                raise ProxyError()
            if target in visited:
                raise ProxyError()
            visited.add(target)
            if upstream_proxy is not None:
                context = _media_tls_context() if urlsplit(target).scheme == "https" else None
                opener = build_opener(HTTPSHandler(context=context), *base_handlers) if context is not None else build_opener(*base_handlers)
            else:
                opener = media_opener(target, *base_handlers)
            headers = {"User-Agent": "Kairo/0.6", "Accept": "*/*", "Accept-Encoding": "identity"}
            if credentials:
                headers.update(saved)
            headers.update(transport or {})
            request = Request(target, headers=headers, method=method)
            if credentials:
                cookie_request = Request(target)
                cookies.add_cookie_header(cookie_request)
                scoped = cookie_request.get_header("Cookie")
                if scoped:
                    explicit = request.get_header("Cookie")
                    if explicit:
                        request.remove_header("Cookie")
                    request.add_unredirected_header("Cookie", (explicit + "; " if explicit else "") + scoped)
            try:
                response = opener.open(request, timeout=timeout)
            except HTTPError as error:
                response = error
            except (OSError, URLError, ValueError, HTTPException):
                raise ProxyError() from None
            status = response.code
            if status not in REDIRECTS:
                if status in EXPIRED:
                    response.close()
                    raise ProxyError(status)
                return response, target
            location = response.headers.get("Location")
            response.close()
            if attempt == 5 or not location:
                raise ProxyError()
            try:
                following = http_url(urljoin(target, location))
            except MediaError:
                raise ProxyError() from None
            if origin(following) != origin(target):
                credentials = False
            target = following
        raise ProxyError()

    def open(self, identifier, method, transport):
        with self.lock:
            generation = self.generation
        route = self.route(identifier)
        try:
            return self.upstream(route.url, method, {} if route.manifest else transport)
        except ProxyError as error:
            if error.status not in EXPIRED:
                raise
        with self.refresh_lock:
            with self.lock:
                changed = self.generation != generation
            if not changed:
                self.refresh()
            self.refresh_parent(identifier)
        route = self.route(identifier)
        return self.upstream(route.url, method, {} if route.manifest else transport)

    def refresh_parent(self, identifier, depth=0):
        route = self.route(identifier)
        if not route.parent:
            return
        if depth >= MAX_DEPTH:
            raise ProxyError()
        self.refresh_parent(route.parent, depth + 1)
        parent = self.route(route.parent)
        response, final = self.upstream(parent.url)
        try:
            if response.code != 200:
                raise ProxyError()
            raw = response.read(MAX_MANIFEST + 1)
            self.manifest(raw, final, route.parent)
        finally:
            response.close()

    def manifest(self, raw, base, parent):
        if len(raw) > MAX_MANIFEST:
            raise ProxyError()
        try:
            content = raw.decode("utf-8-sig")
        except UnicodeError:
            raise ProxyError() from None
        if not content.lstrip().startswith("#EXTM3U") or not re.search(r"(?m)^\s*#EXT-X-", content):
            raise ProxyError()
        protected = {parent}
        lines = []
        next_manifest = False
        with self.lock:
            self.routes[parent].manifest = True
            for line in content.splitlines():
                stripped = line.strip()
                if stripped and not stripped.startswith("#"):
                    target = http_url(urljoin(base, stripped))
                    hint = next_manifest or urlsplit(target).path.lower().endswith((".m3u8", ".m3u"))
                    line = self.route_url(self.register(target, parent, hint, protected))
                    next_manifest = False
                elif stripped.startswith("#"):
                    manifest_tag = stripped.startswith(("#EXT-X-MEDIA:", "#EXT-X-I-FRAME-STREAM-INF:", "#EXT-X-RENDITION-REPORT:", "#EXT-X-IMAGE-STREAM-INF:"))
                    def rewrite(match):
                        target = http_url(urljoin(base, match["uri"]))
                        hint = manifest_tag or urlsplit(target).path.lower().endswith((".m3u8", ".m3u"))
                        return match["name"] + '"' + self.route_url(self.register(target, parent, hint, protected)) + '"'
                    line = URI_ATTRIBUTE.sub(rewrite, line)
                    if stripped.startswith("#EXT-X-STREAM-INF:"):
                        next_manifest = True
                lines.append(line)
        output = ("\n".join(lines) + "\n").encode("utf-8")
        if len(output) > MAX_MANIFEST:
            raise ProxyError()
        return output


class ProxyServer(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = MAX_CONNECTIONS

    def __init__(self, address, proxy):
        self.proxy = proxy
        self.slots = threading.BoundedSemaphore(MAX_CONNECTIONS)
        super().__init__(address, ProxyHandler)

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            try:
                request.sendall(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            except OSError:
                pass
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except Exception:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def handle_error(self, request, client_address):
        pass


class ProxyHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def setup(self):
        super().setup()
        self.connection.settimeout(TIMEOUT)
        self.started = False

    def log_message(self, *args):
        pass

    def safe_error(self, status=502):
        if self.started:
            self.close_connection = True
            return
        body = (SAFE_ERROR + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.started = True
        self.close_connection = True
        if self.command != "HEAD":
            self.wfile.write(body)

    def identifier(self):
        expected = "127.0.0.1:%d" % self.server.server_port
        if self.client_address[0] != "127.0.0.1" or self.headers.get_all("Host") != [expected] or self.headers.get("Origin") is not None:
            raise ProxyError(403)
        match = re.fullmatch(r"/([A-Za-z0-9_-]{32})/(root|register|[A-Za-z0-9_-]{24})", self.path)
        if not match or not secrets.compare_digest(match[1], self.server.proxy.token):
            raise ProxyError(404)
        return match[2]

    def do_POST(self):
        try:
            if self.identifier() != "register" or self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower() != "application/json" or self.headers.get("Transfer-Encoding"):
                raise ProxyError(400)
            length = self.headers.get("Content-Length", "")
            if not length.isdigit() or not 0 < int(length) <= 24576:
                raise ProxyError(400)
            raw = self.rfile.read(int(length))
            data = json.loads(raw.decode("utf-8"))
            if not isinstance(data, dict) or set(data) != {"url"}:
                raise ProxyError(400)
            identifier = self.server.proxy.register(data["url"])
            output = json.dumps({"ok": True, "url": self.server.proxy.route_url(identifier), "headers": {}}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(output)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.started = True
            self.close_connection = True
            self.wfile.write(output)
        except (ProxyError, MediaError, ValueError, TypeError, OSError) as error:
            try:
                self.safe_error(error.status if isinstance(error, ProxyError) else 400)
            except OSError:
                pass

    def do_HEAD(self):
        self.transfer(head=True)

    def do_GET(self):
        self.transfer(head=False)

    def transfer(self, head):
        response = None
        try:
            identifier = self.identifier()
            if identifier == "register":
                raise ProxyError(405)
            transport = {}
            requested_range = self.headers.get("Range")
            if requested_range:
                if not re.fullmatch(r"bytes=(?:[0-9]{1,20}-[0-9]{0,20}|-[0-9]{1,20})", requested_range):
                    raise ProxyError(416)
                transport["Range"] = requested_range
                value = self.headers.get("If-Range")
                if value and len(value) <= 1024 and not any(ord(c) < 32 or ord(c) == 127 for c in value):
                    transport["If-Range"] = value
            proxy = self.server.proxy
            response, final = proxy.open(identifier, "HEAD" if head else "GET", transport)
            # A tunnel may briefly lose its upstream before any bytes arrive.
            # Only replay a safe audio GET, once, before committing headers.
            if (not head and identifier == "root" and proxy.metadata["kind"] == "audio"
                    and response.code in {502, 503, 504} and not response.headers.get("Retry-After")):
                response.close()
                time.sleep(0.35)
                response, final = proxy.open(identifier, "GET", transport)
            if head and response.code in {405, 501}:
                response.close()
                response, final = proxy.open(identifier, "GET", transport)
            if response.code not in {200, 206}:
                if response.code == 416:
                    self.send_response(416)
                    self.send_header("Content-Length", "0")
                    content_range = response.headers.get("Content-Range", "")
                    if re.fullmatch(r"bytes \*/[0-9]{1,20}", content_range):
                        self.send_header("Content-Range", content_range)
                    self.send_header("Connection", "close")
                    self.end_headers()
                    self.started = self.close_connection = True
                    return
                raise ProxyError(404 if response.code == 404 else 502)
            content_type = response.headers.get("Content-Type", "").split(";", 1)[0].strip().lower()
            manifest = proxy.route(identifier).manifest or content_type in MANIFEST_TYPES or urlsplit(final).path.lower().endswith((".m3u8", ".m3u"))
            prefix = b"" if head else response.read(512)
            manifest = manifest or prefix.lstrip(b"\xef\xbb\xbf \t\r\n").startswith(b"#EXTM3U")
            body = None
            if manifest and not head:
                if response.code != 200:
                    response.close()
                    response, final = proxy.open(identifier, "GET", {})
                    if response.code != 200:
                        raise ProxyError()
                    prefix = b""
                raw = prefix + response.read(MAX_MANIFEST + 1 - len(prefix))
                body = proxy.manifest(raw, final, identifier)
            self.send_response(200 if manifest else response.code)
            self.send_header("Connection", "close")
            if manifest:
                self.send_header("Content-Type", "application/vnd.apple.mpegurl")
                self.send_header("Cache-Control", "no-store")
                if body is not None:
                    self.send_header("Content-Length", str(len(body)))
            else:
                for name in ("Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified"):
                    value = response.headers.get(name)
                    if value and len(value) <= 4096 and not any(ord(c) < 32 or ord(c) == 127 for c in value):
                        self.send_header(name, value)
            self.end_headers()
            self.started = self.close_connection = True
            if head:
                return
            if body is not None:
                self.wfile.write(body)
                return
            self.wfile.write(prefix)
            # Resume interrupted static transfers only when we can verify the
            # representation and exact byte offsets before writing more data.
            length = response.headers.get("Content-Length", "")
            field = "ETag" if re.fullmatch(r'"[!#-~]{0,1022}"', response.headers.get("ETag", "")) else "Last-Modified"
            validator = response.headers.get(field, "")
            span = re.fullmatch(r"bytes ([0-9]{1,20})-([0-9]{1,20})/([0-9]{1,20})", response.headers.get("Content-Range", ""))
            remaining = int(length) if re.fullmatch(r"[0-9]{1,20}", length) else 0
            start, end, total = 0, remaining - 1, remaining
            if response.code == 206 and span:
                start, end, total = map(int, span.groups())
            retries = 2 if (re.fullmatch(r"[ -~]{1,1024}", validator) and remaining and end - start + 1 == remaining and end < total
                            and (response.code == 200 or span) and not response.headers.get("Content-Encoding")) else 0
            remaining -= len(prefix)
            while True:
                try:
                    block = response.read1(CHUNK)
                except (OSError, HTTPException):
                    block = b""
                if block:
                    self.wfile.write(block)
                    remaining -= len(block)
                    continue
                if not retries or remaining <= 0:
                    break
                retries -= 1
                response.close()
                offset = end + 1 - remaining
                response, _ = proxy.open(identifier, "GET", {
                    "Range": f"bytes={offset}-{end}", "If-Range": validator})
                if (response.code != 206 or response.headers.get("Content-Range") != f"bytes {offset}-{end}/{total}"
                        or response.headers.get("Content-Length") != str(remaining)
                        or response.headers.get("Content-Encoding")
                        or response.headers.get(field) != validator):
                    break
        except (ProxyError, MediaError, OSError, URLError, ValueError, KeyError, HTTPException) as error:
            try:
                self.safe_error(error.status if isinstance(error, ProxyError) and error.status in {400, 403, 404, 405, 416, 503} else 502)
            except OSError:
                pass
        finally:
            if response is not None:
                response.close()


def inspect_media(request):
    """Classify a shared HLS source without trusting a player's seekability flag."""
    response = None
    deadline = time.monotonic() + 12
    try:
        target = http_url(request.get("url"))
        proxy = MediaProxy(lambda: {"ok": True, "url": target, "headers": request.get("headers", {})})
        seen = set()
        for _ in range(4):
            if target in seen:
                raise ProxyError()
            seen.add(target)
            response, final = proxy.upstream(target, deadline=deadline)
            if response.code != 200:
                raise ProxyError()
            read = getattr(response, "read1", response.read)
            raw = bytearray()
            while len(raw) < 512:
                if time.monotonic() >= deadline:
                    raise ProxyError()
                block = read(512 - len(raw))
                if not block:
                    break
                raw.extend(block)
            if not bytes(raw).lstrip(b"\xef\xbb\xbf \t\r\n").startswith(b"#EXTM3U"):
                return {"ok": True, "is_hls": False}
            while len(raw) <= INSPECT_MAX:
                if time.monotonic() >= deadline:
                    raise ProxyError()
                block = read(min(CHUNK, INSPECT_MAX + 1 - len(raw)))
                if not block:
                    break
                raw.extend(block)
            if len(raw) > INSPECT_MAX:
                raise ProxyError()
            content = raw.decode("utf-8-sig")
            if not re.search(r"(?m)^\s*#EXT-X-", content):
                return {"ok": True, "is_hls": False}
            if re.search(r"(?m)^\s*#EXT-X-(?:ENDLIST\s*$|PLAYLIST-TYPE:\s*VOD\s*$)", content):
                return {"ok": True, "is_hls": True, "is_live": False}
            if re.search(r"(?m)^\s*#EXT-X-TARGETDURATION:", content):
                return {"ok": True, "is_hls": True, "is_live": True}
            variant = None
            following = False
            for line in content.splitlines():
                line = line.strip()
                if following and line and not line.startswith("#"):
                    variant = line
                    break
                if line.startswith("#EXT-X-STREAM-INF:"):
                    following = True
            if variant is None:
                raise ProxyError()
            target = http_url(urljoin(final, variant))
            response.close()
            response = None
        raise ProxyError()
    except (ProxyError, MediaError, OSError, URLError, ValueError, TypeError, HTTPException):
        return {"ok": False, "error": SAFE_ERROR}
    finally:
        if response is not None:
            response.close()


def register_proxy(request):
    try:
        parsed = urlsplit(request.get("proxy_url", ""))
        if parsed.scheme != "http" or parsed.hostname != "127.0.0.1" or parsed.username is not None or parsed.password is not None or not parsed.port or parsed.query or parsed.fragment:
            raise ProxyError()
        match = re.fullmatch(r"/([A-Za-z0-9_-]{32})/root", parsed.path)
        if not match:
            raise ProxyError()
        target = http_url(request.get("url"))
        body = json.dumps({"url": target}).encode("utf-8")
        endpoint = "http://127.0.0.1:%d/%s/register" % (parsed.port, match[1])
        call = Request(endpoint, data=body, headers={"Content-Type": "application/json"}, method="POST")
        with build_opener(NoRedirect()).open(call, timeout=TIMEOUT) as response:
            raw = response.read(4097)
        if len(raw) > 4096:
            raise ProxyError()
        result = json.loads(raw)
        if not isinstance(result, dict) or result.get("ok") is not True or result.get("headers") != {}:
            raise ProxyError()
        expected = "http://127.0.0.1:%d/%s/" % (parsed.port, match[1])
        if not isinstance(result.get("url"), str) or not result["url"].startswith(expected) or not re.fullmatch(r"[A-Za-z0-9_-]{24}", result["url"][len(expected):]):
            raise ProxyError()
        return result
    except (ProxyError, MediaError, OSError, URLError, ValueError, TypeError):
        return {"ok": False, "error": SAFE_ERROR}


def open_lease(path):
    if os.name != "nt":
        return path.open("rb")
    # Windows CRT readers normally prevent the player from revoking
    # the lease by unlinking it, especially during shutdown.
    import _winapi
    import msvcrt
    share_read_write_delete = 1 | 2 | 4
    handle = _winapi.CreateFile(str(path), _winapi.GENERIC_READ,
                                share_read_write_delete, 0, _winapi.OPEN_EXISTING, 0, 0)
    try:
        fd = msvcrt.open_osfhandle(handle, os.O_RDONLY | os.O_BINARY)
    except OSError:
        _winapi.CloseHandle(handle)
        raise
    return os.fdopen(fd, "rb")


def state_matches(path, contents):
    try:
        if path.is_symlink():
            return False
        with open_lease(path) as stream:
            return stream.read(len(contents) + 1) == contents
    except OSError:
        return False


def serve_proxy(request, owner_watch):
    state = None
    ready_bytes = None
    cancelled = threading.Event()
    previous_signals = {}
    try:
        config = Path(request.get("config_dir", "")).resolve(strict=True)
        state = Path(request.get("state_path", ""))
        owner = request.get("owner")
        if not config.is_dir() or not state.is_absolute() or state.is_symlink() or state.exists() or isinstance(owner, bool) or not isinstance(owner, int) or not 0 < owner <= 2147483647:
            raise ProxyError()
        parent = state.parent.resolve()
        if parent != config and config not in parent.parents:
            raise ProxyError()
        parent.mkdir(parents=True, exist_ok=True)
        resolve_request = {"action": "resolve", "config_dir": str(config), "source_id": request.get("source_id"), "item_id": request.get("item_id")}
        if request.get("action") == "proxy-session":
            source = session_source(request)
            resolver = lambda: source
        else:
            resolver = lambda: handle_request(resolve_request)
        parent_pid = os.getppid()
        if parent_pid <= 1:
            raise ProxyError()
        with owner_watch(owner) as alive, owner_watch(parent_pid) as parent_alive:
            if not alive() or not parent_alive():
                raise ProxyError()
            for name in (signal.SIGTERM, signal.SIGINT):
                previous_signals[name] = signal.signal(name, lambda *_: cancelled.set())
            with MediaProxy(resolver) as proxy:
                if not alive() or not parent_alive() or os.getppid() != parent_pid or cancelled.is_set():
                    raise ProxyError()
                ready = {"ok": True, "url": proxy.url, "headers": {}, **proxy.metadata}
                ready_bytes = json.dumps(ready, ensure_ascii=False).encode("utf-8")
                temporary = str(state) + ".tmp"
                descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                try:
                    with os.fdopen(descriptor, "wb") as stream:
                        stream.write(ready_bytes)
                        stream.flush()
                        os.fsync(stream.fileno())
                    os.replace(temporary, state)
                finally:
                    if os.path.exists(temporary):
                        os.unlink(temporary)
                # A one-file bundle has a bootloader parent. Cancelling that
                # parent alone must not leave its proxy child serving while
                # mpv continues with unrelated media. The retained ready file
                # also binds this listener to this particular playback session.
                while (not cancelled.wait(0.1) and alive() and parent_alive()
                       and os.getppid() == parent_pid and state_matches(state, ready_bytes)):
                    pass
        return {"ok": True, "stopped": True}
    except (ProxyError, MediaError, OSError, ValueError, TypeError) as exc:
        if isinstance(exc, (ProxyError, MediaError)) and exc.status in AUTH_HTTP_STATUSES:
            return {"ok": False, "error": AUTH_ERROR}
        if isinstance(exc, ProxyError) and _safe_tls_message(exc.message):
            return {"ok": False, "error": exc.message}
        if isinstance(exc, MediaError) and _safe_tls_message(str(exc)):
            return {"ok": False, "error": str(exc)}
        return {"ok": False, "error": SAFE_ERROR}
    finally:
        for name, handler in previous_signals.items():
            signal.signal(name, handler)
        if state is not None and ready_bytes is not None:
            try:
                if state_matches(state, ready_bytes):
                    state.unlink()
            except OSError:
                pass
