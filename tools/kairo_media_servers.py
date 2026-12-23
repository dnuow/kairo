"""On-demand media browsing for self-hosted servers and network libraries."""
from __future__ import annotations

import base64
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import ctypes
import hashlib
import http.client
import ipaddress
import json
import mimetypes
import os
from pathlib import Path
import re
import secrets
import shutil
import selectors
import socket
import ssl
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qsl, quote, unquote, unquote_plus, urlencode, urljoin, urlsplit, urlunsplit
from urllib.request import HTTPHandler, HTTPSHandler, HTTPRedirectHandler, ProxyHandler, Request, build_opener
import xml.etree.ElementTree as ET

SSDP_GROUP = ("239.255.255.250", 1900)


TYPES = {"subsonic", "jellyfin", "emby", "webdav", "upnp", "http"}
MAX_BODY = 8 * 1024 * 1024
MAX_STORE = 2 * 1024 * 1024
MAX_SOURCES = 128
TIMEOUT = 12
PAGE_SIZE = 100
AUDIO = {"mp3", "flac", "wav", "m4a", "ogg", "opus", "aac", "wma", "aiff", "aif", "alac", "mka", "mp2", "ac3", "ape", "wv", "dsf", "dff"}
VIDEO = {"mkv", "mp4", "webm", "avi", "mov", "m4v", "ts", "m2ts", "mpg", "mpeg", "wmv", "flv", "ogv", "vob", "mts"}
PLAYLIST = {"m3u", "m3u8", "pls"}
SENSITIVE_QUERY = re.compile(r"(?:token|api.?key|password|passwd|secret|signature|credential|authorization|^auth$|^key$|^sig$|^expires$|^expiry$|^policy$|^x-amz-|^x-goog-|^key-pair-id$)", re.I)
FORBIDDEN_HEADERS = {"host", "connection", "content-length", "transfer-encoding", "proxy-authorization", "proxy-connection", "upgrade", "range", "accept-encoding"}


AUTH_HTTP_STATUSES = (401, 403)
AUTH_ERROR = "The server rejected this sign-in or request headers."


class MediaError(Exception):
    def __init__(self, message, status=None):
        super().__init__(message)
        self.status = status


def text(value, maximum=4096, allow_empty=True):
    if not isinstance(value, str) or len(value) > maximum or any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise MediaError("A connection field contains invalid text.")
    if not allow_empty and not value.strip():
        raise MediaError("Complete the required connection fields.")
    return value


def safe_label(value, fallback="Media"):
    if not isinstance(value, (str, int, float)):
        return fallback
    clean = re.sub(r"[\x00-\x1f\x7f]", " ", str(value)).strip()[:1024]
    return clean or fallback


def http_url(value):
    value = text(value, 16384, False).strip()
    try:
        parts = urlsplit(value)
        port = parts.port
    except ValueError:
        raise MediaError("Enter a valid HTTP or HTTPS server URL.") from None
    if parts.scheme.lower() not in {"http", "https"} or not parts.hostname or parts.username is not None or parts.password is not None:
        raise MediaError("Use an HTTP or HTTPS URL without a username or password in the address.")
    if parts.fragment or any(c.isspace() for c in parts.netloc) or "\\" in value or (port is not None and not 1 <= port <= 65535):
        raise MediaError("Enter a valid HTTP or HTTPS server URL.")
    try:
        host = parts.hostname.encode("idna").decode("ascii")
    except UnicodeError:
        raise MediaError("Enter a valid HTTP or HTTPS server URL.") from None
    netloc = ("[" + host + "]" if ":" in host else host) + (":" + str(port) if port is not None else "")
    normalized_path = quote(re.sub(r"%(?![0-9a-fA-F]{2})", "%25", parts.path or "/"), safe="/%:@!$&'()*+,;=-._~")
    normalized_query = quote(re.sub(r"%(?![0-9a-fA-F]{2})", "%25", parts.query), safe="%/?@:!$&'()*+,;=-._~[]")
    return urlunsplit((parts.scheme.lower(), netloc, normalized_path, normalized_query, ""))


def origin(url):
    p = urlsplit(url)
    return p.scheme.lower(), (p.hostname or "").lower(), p.port or (443 if p.scheme.lower() == "https" else 80)


def clean_url(url):
    p = urlsplit(url)
    return urlunsplit((p.scheme, p.netloc, p.path, "", ""))


def append_url(base, endpoint, params=None):
    p = urlsplit(base)
    query = parse_qsl(p.query, keep_blank_values=True)
    if params:
        query.extend((k, str(v)) for k, v in params.items() if v is not None)
    return urlunsplit((p.scheme, p.netloc, p.path.rstrip("/") + "/" + endpoint.lstrip("/"), urlencode(query), ""))


def with_base_query(url, base):
    """Retain tunnel parameters without re-encoding a resource's signed query."""
    parsed = urlsplit(url)
    present = {unquote_plus(value.split("=", 1)[0]) for value in parsed.query.split("&") if value}
    inherited = [value for value in urlsplit(base).query.split("&") if value and unquote_plus(value.split("=", 1)[0]) not in present]
    query = "&".join(inherited + ([parsed.query] if parsed.query else []))
    return urlunsplit((parsed.scheme, parsed.netloc, parsed.path, query, ""))


def media_kind(path, mime="", default=None):
    ext = unquote(urlsplit(path).path).rsplit(".", 1)[-1].lower()
    mime = (mime or "").split(";", 1)[0].strip().lower()
    if ext in PLAYLIST or mime in {"audio/x-mpegurl", "audio/mpegurl", "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/x-scpls"}:
        return "playlist"
    if ext in AUDIO or mime.startswith("audio/"):
        return "audio"
    if ext in VIDEO or mime.startswith("video/"):
        return "video"
    return default


def number(value, default=0):
    try:
        result = float(value)
        return result if 0 <= result < 1e18 else default
    except (ValueError, TypeError):
        return default


def duration(value):
    if isinstance(value, str) and ":" in value:
        result = 0
        for part in value.split(":"):
            result = result * 60 + number(part)
        return result
    return number(value)


def item_id(kind, identity, parent=None):
    data = {"k": kind, "i": str(identity)}
    if parent is not None:
        data["p"] = str(parent)
    raw = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if len(raw) > 12000:
        raise MediaError("The server returned an unsupported media identifier.")
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def parse_id(value, kinds=("folder", "audio", "video", "playlist", "playlist-entry", "album", "artist",
                          "directory", "playlists", "musicfolder", "song", "root", "http")):
    try:
        if not isinstance(value, str) or len(value) > 16384 or not re.fullmatch(r"[A-Za-z0-9_-]+", value):
            raise ValueError()
        data = json.loads(base64.urlsafe_b64decode(value + "=" * (-len(value) % 4)).decode("utf-8"))
        if not isinstance(data, dict) or data.get("k") not in kinds:
            raise ValueError()
        text(data.get("i"), 12000)
        if "p" in data:
            text(data["p"], 12000)
        return data
    except (ValueError, UnicodeError, TypeError, MediaError):
        raise MediaError("This media item is invalid. Refresh the server library.") from None


def parse_xml(raw):
    if len(raw) > MAX_BODY or b"\x00" in raw or re.search(br"<!\s*(?:DOCTYPE|ENTITY)\b", raw, re.I):
        raise MediaError("The server returned an unsupported XML document.")
    try:
        return ET.fromstring(raw)
    except (ET.ParseError, ValueError):
        raise MediaError("The server returned invalid XML.") from None


def local_name(tag):
    return tag.rsplit("}", 1)[-1].split(":")[-1]


def child(element, name):
    return next((x for x in element if local_name(x.tag) == name), None)


def child_text(element, name, default=""):
    found = child(element, name)
    return (found.text or "") if found is not None else default


def descendant_text(element, name, default=""):
    found = next((x for x in element.iter() if local_name(x.tag) == name), None)
    return (found.text or "") if found is not None else default


def checked_headers(value):
    if value is None or value == "" or value == []:
        return {}
    if not isinstance(value, dict) or len(value) > 24:
        raise MediaError("Enter request headers as a small JSON object.")
    result = {}
    for key, entry in value.items():
        if not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9!#$%&'*+.^_`|~-]{1,100}", key) or key.lower() in FORBIDDEN_HEADERS:
            raise MediaError("A request header is not allowed.")
        if key.lower() in {name.lower() for name in result}:
            raise MediaError("A request header was entered more than once.")
        result[key] = text(entry, 4096)
    if sum(len(k) + len(v) for k, v in result.items()) > 12000:
        raise MediaError("The request headers are too large.")
    return result


def set_header(headers, name, value):
    for key in list(headers):
        if key.lower() == name.lower():
            del headers[key]
    headers[name] = value


def _loopback_connection(address, timeout, source_address):
    host, port = address
    if host.lower() != "localhost":
        return socket.create_connection(address, timeout, source_address)
    # Windows may take two seconds to reject ::1 on an IPv4-only listener.
    # Only change the socket destination. HTTP Host, TLS SNI and auth stay intact.
    try:
        return socket.create_connection(("127.0.0.1", port), timeout, source_address)
    except OSError:
        return socket.create_connection(("::1", port), timeout, source_address)


class _LocalHTTP(http.client.HTTPConnection):
    def connect(self):
        self._create_connection = _loopback_connection
        super().connect()


class _LocalHTTPS(http.client.HTTPSConnection):
    def connect(self):
        self._create_connection = _loopback_connection
        super().connect()


class _LocalHandler(HTTPHandler, HTTPSHandler):
    def http_open(self, req):
        return self.do_open(_LocalHTTP, req)

    def https_open(self, req):
        return self.do_open(_LocalHTTPS, req, context=self._context)


def _media_tls_context():
    # Use Windows chain building (including cached and missing intermediates)
    # only for media requests. Other platforms keep urllib's default verifier.
    if sys.platform != "win32":
        return None
    # An explicit PEM bundle selects OpenSSL. Windows otherwise reports the
    # system trust error even when the private chain passes but the name fails.
    if os.environ.get("SSL_CERT_FILE"):
        try:
            context = ssl.create_default_context()
            context.load_verify_locations(cafile=os.environ["SSL_CERT_FILE"])
        except OSError:
            raise MediaError("Cannot read the CA certificates in SSL_CERT_FILE. Check the PEM file.") from None
    else:
        try:
            import truststore
        except ImportError:
            if getattr(sys, "frozen", False):
                raise MediaError("Windows certificate support is missing. Update KAIRO.") from None
            return None
        context = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.set_alpn_protocols(["http/1.1"])
    return context


def media_opener(url, *handlers):
    parsed = urlsplit(url)
    context = _media_tls_context() if parsed.scheme == "https" else None
    if parsed.hostname in {"localhost", "127.0.0.1", "::1"}:
        return build_opener(ProxyHandler({}), _LocalHandler(context=context), *handlers)
    if context is not None:
        return build_opener(HTTPSHandler(context=context), *handlers)
    return build_opener(*handlers)


def certificate_error(exc):
    # Only translate verification codes. Provider messages may include private hostnames.
    code = getattr(exc, "verify_code", None)
    if code in (62, 64, 0x800B010F):
        return "TLS name mismatch. Use the hostname on the certificate in the server URL."
    if code == 9:
        return "TLS certificate is not valid yet. Check the device clock and start date."
    if code == 10:
        return "TLS certificate expired. Check the device clock and renew the certificate."
    if code == 0x800B0101:
        return "TLS certificate expired or not yet valid. Check the clock and certificate dates."
    if code == 18:
        return "Self-signed TLS certificate. Use a certificate trusted by this device."
    if code in (19, 27, 0x800B0109):
        return "Untrusted TLS certificate. Check that this device trusts the issuing CA."
    if code in (2, 20, 21, 0x800B010A):
        return "TLS issuer unavailable. Check the server certificate chain and trusted CAs."
    if code in (23, 0x800B010C):
        return "TLS certificate revoked. Ask the server owner to replace it."
    if code in (26, 0x800B0110):
        return "TLS certificate is not valid for server authentication."
    return "TLS certificate verification failed." + (f" Error code {code}." if isinstance(code, int) else "")


class RestrictedRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        newurl = http_url(newurl)
        if origin(req.full_url) != origin(newurl):
            raise MediaError("The server redirected to another address. Use that server URL directly.")
        redirected = super().redirect_request(req, fp, code, msg, headers, newurl)
        if redirected is not None and req.get_method() == "HEAD":
            redirected.method = "HEAD"
        return redirected


def request_url(url, method="GET", headers=None, body=None, maximum=MAX_BODY):
    url = http_url(url)
    request_headers = {"User-Agent": "Kairo/0.6", "Accept": "*/*", **(headers or {})}
    try:
        req = Request(url, data=body, headers=request_headers, method=method)
        with media_opener(url, RestrictedRedirect()).open(req, timeout=TIMEOUT) as response:
            raw = response.read(maximum + 1)
            if len(raw) > maximum:
                raise MediaError("The server response is too large. Browse a smaller folder.")
            return raw, response.headers, response.geturl()
    except HTTPError as exc:
        if exc.code in AUTH_HTTP_STATUSES:
            raise MediaError(AUTH_ERROR, exc.code) from None
        if exc.code == 404:
            raise MediaError("The server or media item was not found. Check the address and refresh.", 404) from None
        raise MediaError("The server could not complete the request (HTTP %d)." % exc.code, exc.code) from None
    except (URLError, OSError, ValueError, http.client.HTTPException) as exc:
        reason = exc.reason if isinstance(exc, URLError) else exc
        if isinstance(reason, ssl.SSLCertVerificationError):
            raise MediaError(certificate_error(reason)) from None
        if isinstance(reason, ssl.SSLError):
            raise MediaError("TLS handshake failed. Check the HTTPS port and server settings.") from None
        if isinstance(reason, socket.gaierror):
            raise MediaError("DNS lookup failed. Check the server hostname.") from None
        if isinstance(reason, ConnectionRefusedError):
            raise MediaError("Connection refused. Check that the server is running and the port is correct.") from None
        if isinstance(reason, TimeoutError):
            raise MediaError("The server timed out. Check its address and network connection.") from None
        raise MediaError("Could not reach the server. Check its address, tunnel, and connection.") from None


def request_json(url, method="GET", headers=None, body=None):
    headers = dict(headers or {})
    headers["Accept"] = "application/json"
    if body is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(body, ensure_ascii=False).encode("utf-8")
    raw, _, _ = request_url(url, method, headers, body)
    try:
        value = json.loads(raw.decode("utf-8-sig"))
        if not isinstance(value, (dict, list)):
            raise ValueError()
        return value
    except (ValueError, UnicodeError):
        raise MediaError("The server returned an invalid response. Check the server type and URL.") from None


def protect(raw, decrypt=False):
    from ctypes import wintypes

    class Blob(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("data", ctypes.POINTER(ctypes.c_ubyte))]

    buffer = (ctypes.c_ubyte * len(raw)).from_buffer_copy(raw)
    source = Blob(len(raw), buffer)
    target = Blob()
    crypt = ctypes.WinDLL("crypt32", use_last_error=True)
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    function = crypt.CryptUnprotectData if decrypt else crypt.CryptProtectData
    function.argtypes = [ctypes.POINTER(Blob), ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(Blob)]
    function.restype = wintypes.BOOL
    kernel.LocalFree.argtypes = [ctypes.c_void_p]
    kernel.LocalFree.restype = ctypes.c_void_p
    if not function(ctypes.byref(source), None, None, None, None, 1, ctypes.byref(target)):
        raise MediaError("Windows could not open this account's saved media-server sign-ins.")
    try:
        return ctypes.string_at(target.data, target.size)
    finally:
        kernel.LocalFree(target.data)


class Store:
    def __init__(self, directory):
        if not isinstance(directory, str) or not directory or "\x00" in directory:
            raise MediaError("The player configuration folder is unavailable.")
        self.root = Path(directory).expanduser()
        if not self.root.is_absolute():
            raise MediaError("The player configuration folder must be an absolute path.")
        self.root.mkdir(parents=True, exist_ok=True)
        self.file = self.root / "kairo-media-servers.json"
        self.lockfile = self.root / "kairo-media-servers.lock"

    @contextmanager
    def locked(self):
        if self.lockfile.is_symlink():
            raise MediaError("The media-server settings cannot be opened safely.")
        fd = os.open(self.lockfile, os.O_RDWR | os.O_CREAT, 0o600)
        with os.fdopen(fd, "r+b", buffering=0) as stream:
            deadline = time.monotonic() + 5
            while True:
                try:
                    if os.name == "nt":
                        import msvcrt
                        stream.seek(0)
                        msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
                    else:
                        import fcntl
                        fcntl.flock(stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except OSError:
                    if time.monotonic() >= deadline:
                        raise MediaError("Media-server settings are busy. Try again.") from None
                    time.sleep(0.025)
            try:
                if os.fstat(stream.fileno()).st_size == 0:
                    stream.write(b"0")
                yield
            finally:
                if os.name == "nt":
                    import msvcrt
                    stream.seek(0)
                    msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
                else:
                    import fcntl
                    fcntl.flock(stream.fileno(), fcntl.LOCK_UN)

    def read_unlocked(self):
        if self.file.is_symlink():
            raise MediaError("The media-server settings cannot be opened safely.")
        if not self.file.exists():
            return {"version": 1, "sources": []}
        if self.file.stat().st_size > MAX_STORE:
            raise MediaError("The saved media-server settings are too large.")
        try:
            data = json.loads(self.file.read_text(encoding="utf-8"))
            if isinstance(data, dict) and "protected" in data:
                if os.name != "nt":
                    raise MediaError("These sign-ins belong to a Windows account. Add the connections again.")
                data = json.loads(protect(base64.b64decode(data["protected"], validate=True), True).decode("utf-8"))
            if not isinstance(data, dict) or data.get("version") != 1 or not isinstance(data.get("sources"), list) or len(data["sources"]) > MAX_SOURCES:
                raise ValueError()
            return data
        except (ValueError, UnicodeError, KeyError, TypeError):
            raise MediaError("The saved media-server settings could not be read.") from None

    def snapshot(self):
        with self.locked():
            return self.read_unlocked()

    def update(self, callback):
        with self.locked():
            data = self.read_unlocked()
            result = callback(data)
            raw = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            if len(raw) > MAX_STORE:
                raise MediaError("The saved media-server settings are too large.")
            if os.name == "nt":
                raw = json.dumps({"version": 1, "protected": base64.b64encode(protect(raw)).decode("ascii")}).encode("utf-8")
            if len(raw) > MAX_STORE:
                raise MediaError("The saved media-server settings are too large.")
            fd, temporary = tempfile.mkstemp(prefix=".kairo-media-", suffix=".tmp", dir=self.root)
            try:
                with os.fdopen(fd, "wb") as stream:
                    stream.write(raw)
                    stream.flush()
                    os.fsync(stream.fileno())
                os.replace(temporary, self.file)
            finally:
                if os.path.exists(temporary):
                    os.unlink(temporary)
            return result


def public_source(source):
    result = {key: source[key] for key in ("id", "name", "type", "username", "media_base_url") if key in source}
    result["url"] = clean_url(source["url"])
    if result.get("media_base_url"):
        result["media_base_url"] = clean_url(result["media_base_url"])
    result.update(has_password=bool(source.get("password")), has_api_key=bool(source.get("api_key")),
                  has_headers=bool(source.get("headers")), has_credentials=bool(source.get("password") or source.get("api_key") or source.get("headers")),
                  has_url_query=bool(urlsplit(source["url"]).query))
    return result


def source_fingerprint(source):
    return hashlib.sha256(json.dumps({k: v for k, v in source.items() if not k.startswith("_")}, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()


def validate_source(draft, old=None):
    if not isinstance(draft, dict):
        raise MediaError("Complete the media-server connection fields.")
    source = dict(old or {})
    for key in ("name", "type", "url", "username", "password", "api_key", "media_base_url"):
        if key in draft:
            source[key] = text(draft[key], 16384 if key in {"url", "media_base_url"} else 4096)
    if "headers" in draft:
        source["headers"] = checked_headers(draft["headers"])
    if source.get("type") not in TYPES:
        raise MediaError("Choose a supported media-server type.")
    source["url"] = http_url(source.get("url"))
    if old and source["url"] == clean_url(old["url"]):
        source["url"] = old["url"]
    if source.get("media_base_url"):
        source["media_base_url"] = http_url(source["media_base_url"])
        if old and old.get("media_base_url") and source["media_base_url"] == clean_url(old["media_base_url"]):
            source["media_base_url"] = old["media_base_url"]
    source["name"] = safe_label(source.get("name"), urlsplit(source["url"]).hostname or "Media server")[:160]
    if not source.get("id"):
        source["id"] = secrets.token_hex(12)
    if old and source_fingerprint(source) != source_fingerprint(old):
        source.pop("_token", None)
        source.pop("_user_id", None)
        source.pop("_key_user_checked", None)
    source.setdefault("_device_id", secrets.token_hex(16))
    return source


def saved_source(data, identifier):
    if not isinstance(identifier, str):
        raise MediaError("Choose a saved media server.")
    found = next((s for s in data["sources"] if isinstance(s, dict) and s.get("id") == identifier), None)
    if not found:
        raise MediaError("This media server was removed. Add it again to play its items.")
    return found


class Client:
    def __init__(self, source):
        self.source = source
        self.base = source["url"]
        self.type = source["type"]
        self.session_changed = False
        self.upnp_description = None

    def headers(self, url=None):
        target = url or self.base
        allowed = {origin(self.base)}
        if self.source.get("media_base_url"):
            allowed.add(origin(self.source["media_base_url"]))
        return dict(self.source.get("headers") or {}) if origin(target) in allowed else {}

    def basic_headers(self, url=None):
        target = url or self.base
        headers = self.headers(target)
        allowed = origin(target) == origin(self.base) or self.source.get("media_base_url") and origin(target) == origin(self.source["media_base_url"])
        if allowed and self.source.get("username"):
            login = (self.source["username"] + ":" + self.source.get("password", "")).encode("utf-8")
            set_header(headers, "Authorization", "Basic " + base64.b64encode(login).decode("ascii"))
        elif allowed and self.source.get("api_key"):
            set_header(headers, "Authorization", "Bearer " + self.source["api_key"])
        return headers

    def sub_url(self, endpoint, params=None):
        auth = {"v": "1.16.1", "c": "Kairo", "f": "json"}
        if self.source.get("api_key"):
            auth["apiKey"] = self.source["api_key"]
        else:
            username = self.source.get("username", "")
            password = self.source.get("password", "")
            if not username:
                raise MediaError("Enter a Subsonic username and password, or an API key.")
            salt = secrets.token_hex(12)
            auth.update(u=username, s=salt, t=hashlib.md5((password + salt).encode("utf-8"), usedforsecurity=False).hexdigest())
        auth.update(params or {})
        return append_url(self.base, "rest/" + endpoint + ".view", auth)

    def sub(self, endpoint, params=None):
        data = request_json(self.sub_url(endpoint, params), headers=self.headers())
        data = data.get("subsonic-response") if isinstance(data, dict) else None
        if not isinstance(data, dict):
            raise MediaError("This address did not return a Subsonic response.")
        if data.get("status") != "ok":
            code = str((data.get("error") or {}).get("code", ""))
            if code in {"40", "41", "42", "43", "44"}:
                raise MediaError("Subsonic rejected the username, password, or API key.", 401)
            raise MediaError("The Subsonic server could not complete this request.")
        return data

    def sub_item(self, entry, kind="song"):
        if not isinstance(entry, dict) or entry.get("id") is None:
            return None
        actual = "video" if entry.get("isVideo") else "audio"
        if kind in {"album", "artist", "directory", "musicfolder", "playlists"}:
            actual = "folder"
        cover = entry.get("coverArt")
        return {"id": item_id(kind, entry["id"]), "title": safe_label(entry.get("title") or entry.get("name")),
                "cover": item_id("sub-cover", cover) if isinstance(cover, str) and 0 < len(cover) <= 512 else None,
                "kind": actual, "artist": safe_label(entry.get("artist"), ""), "album": safe_label(entry.get("album"), ""),
                "duration": duration(entry.get("duration")), "size": number(entry.get("size"))}

    def sub_browse(self, container, query, offset, limit):
        if query:
            data = self.sub("search3", {"query": query, "songCount": limit, "songOffset": offset, "albumCount": 0, "artistCount": 0})
            rows = [(x, "song") for x in (data.get("searchResult3") or {}).get("song", [])]
        elif not container:
            names = (("albums", "Albums"), ("artists", "Artists"), ("folders", "Music folders"), ("playlists", "Playlists"))
            return {"items": [{"id": item_id("root", key), "title": label, "kind": "folder"} for key, label in names], "offset": 0, "total": 4}
        else:
            ref = parse_id(container)
            kind, identity = ref["k"], ref["i"]
            if kind == "root" and identity == "albums":
                data = self.sub("getAlbumList2", {"type": "alphabeticalByName", "size": limit, "offset": offset})
                rows = [(x, "album") for x in (data.get("albumList2") or {}).get("album", [])]
            elif kind == "root" and identity == "artists":
                data = self.sub("getArtists")
                rows = [(x, "artist") for group in (data.get("artists") or {}).get("index", []) for x in group.get("artist", [])]
                return self.slice_items([self.sub_item(x, k) for x, k in rows], offset, limit)
            elif kind == "root" and identity == "folders":
                data = self.sub("getMusicFolders")
                rows = [(x, "musicfolder") for x in (data.get("musicFolders") or {}).get("musicFolder", [])]
                return self.slice_items([self.sub_item(x, k) for x, k in rows], offset, limit)
            elif kind == "root" and identity == "playlists":
                data = self.sub("getPlaylists")
                rows = [(x, "playlists") for x in (data.get("playlists") or {}).get("playlist", [])]
                return self.slice_items([self.sub_item(x, k) for x, k in rows], offset, limit)
            elif kind == "musicfolder":
                data = self.sub("getIndexes", {"musicFolderId": identity})
                indexes = data.get("indexes") or {}
                rows = [(x, "directory") for group in indexes.get("index", []) for x in group.get("artist", [])]
                rows.extend((x, "directory" if x.get("isDir") else "song") for x in indexes.get("child", []))
                return self.slice_items([self.sub_item(x, k) for x, k in rows], offset, limit)
            elif kind in {"album", "artist", "directory", "playlists"}:
                endpoint, section, field = {"album": ("getAlbum", "album", "song"), "artist": ("getArtist", "artist", "album"),
                                            "directory": ("getMusicDirectory", "directory", "child"), "playlists": ("getPlaylist", "playlist", "entry")}[kind]
                data = self.sub(endpoint, {"id": identity})
                rows = [(x, "album" if kind == "artist" else "directory" if x.get("isDir") else "song") for x in (data.get(section) or {}).get(field, [])]
                return self.slice_items([self.sub_item(x, k) for x, k in rows], offset, limit)
            else:
                raise MediaError("This is not a browsable Subsonic folder.")
        items = [self.sub_item(x, kind) for x, kind in rows[:limit]]
        items = [x for x in items if x]
        return {"items": items, "offset": offset, "next_offset": offset + limit if len(rows) >= limit else None}

    @staticmethod
    def slice_items(items, offset, limit):
        items = [x for x in items if x is not None]
        return {"items": items[offset:offset + limit], "offset": offset, "total": len(items),
                "next_offset": offset + limit if offset + limit < len(items) else None}

    def jelly_header(self, token=None):
        scheme = "MediaBrowser" if self.type == "jellyfin" else "Emby"
        header = scheme + ' Client="Kairo", Device="Kairo", DeviceId="' + self.source["_device_id"] + '", Version="0.6"'
        if self.type == "jellyfin" and token:
            header += ', Token="' + token.replace("\\", "\\\\").replace('"', '\\"') + '"'
        headers = self.headers()
        set_header(headers, "Authorization", header)
        if self.type == "emby" and token:
            set_header(headers, "X-Emby-Token", token)
        return headers

    def jelly_login(self):
        token = self.source.get("api_key") or self.source.get("_token")
        if token:
            return token
        if not self.source.get("username"):
            raise MediaError("Enter a username and password, or an access token / API key.")
        data = request_json(append_url(self.base, "Users/AuthenticateByName"), "POST", self.jelly_header(),
                            {"Username": self.source["username"], "Pw": self.source.get("password", "")})
        if not isinstance(data, dict) or not isinstance(data.get("AccessToken"), str) or not (data.get("User") or {}).get("Id"):
            raise MediaError("The server did not return a valid sign-in.")
        self.source["_token"] = text(data["AccessToken"], 4096, False)
        self.source["_user_id"] = str(data["User"]["Id"])
        self.session_changed = True
        return self.source["_token"]

    def jelly(self, endpoint, params=None):
        token = self.jelly_login()
        try:
            return request_json(append_url(self.base, endpoint, params), headers=self.jelly_header(token))
        except MediaError as exc:
            if exc.status != 401 or self.source.get("api_key") or not self.source.get("username"):
                raise
            self.source.pop("_token", None)
            return request_json(append_url(self.base, endpoint, params), headers=self.jelly_header(self.jelly_login()))

    def jelly_user(self):
        self.jelly_login()
        if self.source.get("_user_id") or not self.source.get("api_key") or self.source.get("_key_user_checked"):
            return self.source.get("_user_id")
        current = None
        try:
            current = self.jelly("Users/Me")
        except MediaError as exc:
            if exc.status not in {400, 401, 403, 404, 405}:
                raise
        if isinstance(current, dict) and current.get("Id"):
            self.source["_user_id"] = str(current["Id"])
        elif self.source.get("username"):
            users = self.jelly("Users")
            selected = next((user for user in users if isinstance(user, dict) and str(user.get("Name", "")).casefold() == self.source["username"].casefold()), None) if isinstance(users, list) else None
            if not selected or not selected.get("Id"):
                raise MediaError("This API key could not find the selected user. Check the username or use a user access token.")
            self.source["_user_id"] = str(selected["Id"])
        self.source["_key_user_checked"] = True
        self.session_changed = True
        return self.source.get("_user_id")

    def jelly_item(self, entry):
        if not isinstance(entry, dict) or not entry.get("Id"):
            return None
        kind = "folder" if entry.get("IsFolder") or entry.get("Type") in {"MusicAlbum", "MusicArtist", "Series", "Season", "CollectionFolder", "Folder", "BoxSet", "Playlist", "UserView"} else "audio" if entry.get("MediaType") == "Audio" or entry.get("Type") == "Audio" else "video"
        artists = entry.get("Artists")
        artist = artists[0] if isinstance(artists, list) and artists else entry.get("AlbumArtist")
        tags = entry.get("ImageTags") or {}
        primary = tags.get("Primary") if isinstance(tags, dict) else None
        cover = entry["Id"] if primary else entry.get("AlbumId")
        album_id = entry.get("AlbumId")
        album_fields = {}
        if kind == "audio":
            if isinstance(album_id, str) and re.fullmatch(r"[A-Za-z0-9_-]{1,128}", album_id):
                album_fields["album_id"] = album_id
            album_artist = safe_label(entry.get("AlbumArtist"), "")
            if album_artist:
                album_fields["albumartist"] = album_artist
        return {**album_fields, "id": item_id(kind, entry["Id"]), "title": safe_label(entry.get("Name")), "kind": kind,
                "cover": item_id("jelly-cover", cover) if isinstance(cover, str) and 0 < len(cover) <= 128 else None,
                "track": int(number(entry.get("IndexNumber"))) or None,
                "disc": int(number(entry.get("ParentIndexNumber"))) or None,
                "artist": safe_label(artist, ""), "album": safe_label(entry.get("Album"), ""), "duration": number(entry.get("RunTimeTicks")) / 10000000}

    def jelly_browse(self, container, query, offset, limit, *, importing=False):
        user = self.jelly_user()
        params = {"StartIndex": offset, "Limit": limit, "Fields": "MediaSources,Path", "SortBy": "SortName", "SortOrder": "Ascending"}
        if user:
            params["UserId"] = user
        if container:
            ref = parse_id(container)
            if ref["k"] != "folder":
                raise MediaError("This is not a browsable server folder.")
            params["ParentId"] = ref["i"]
        if importing:
            # Fetch playable descendants in pages rather than one HTTP request per album.
            params.pop("Fields", None)
            params.update(Recursive="true", IncludeItemTypes="Audio,Movie,Episode,MusicVideo,Video,AudioBook")
        elif query:
            params.update(SearchTerm=query, Recursive="true", IncludeItemTypes="Audio,Movie,Episode,MusicVideo,Video,MusicAlbum,Series")
        else:
            params["Recursive"] = "false"
        if not container and not query and user:
            if self.type == "jellyfin":
                try:
                    data = self.jelly("UserViews", {"UserId": user})
                except MediaError as exc:
                    if exc.status not in {404, 405}:
                        raise
                    data = self.jelly("Users/" + quote(user, safe="") + "/Views")
            else:
                data = self.jelly("Users/" + quote(user, safe="") + "/Views")
            if not isinstance(data, dict) or not isinstance(data.get("Items"), list):
                raise MediaError("The server did not return a media library.")
            return self.slice_items([self.jelly_item(x) for x in data["Items"]], offset, limit)
        else:
            endpoint = "Users/" + quote(user, safe="") + "/Items" if self.type == "emby" and user else "Items"
            data = self.jelly(endpoint, params)
        if not isinstance(data, dict) or not isinstance(data.get("Items"), list):
            raise MediaError("The server did not return a media library.")
        returned = data["Items"]
        rows = returned[:limit]
        items = [self.jelly_item(x) for x in rows]
        total = int(number(data.get("TotalRecordCount"), offset + len(returned)))
        return {"items": [x for x in items if x], "offset": offset, "total": total,
                "next_offset": offset + len(rows) if rows and (len(returned) > len(rows) or offset + len(rows) < total) else None}

    def dav_url(self, path=None):
        base = urlsplit(self.base)
        root_path = base.path.rstrip("/") + "/"
        path = path or root_path
        decoded = unquote(path)
        root_decoded = unquote(root_path)
        if not path.startswith("/") or "\\" in decoded or any(p in {"..", "."} for p in decoded.split("/")) or not (decoded == root_decoded.rstrip("/") or decoded.startswith(root_decoded)):
            raise MediaError("The WebDAV item is outside the configured folder.")
        return http_url(urlunsplit((base.scheme, base.netloc, path, base.query, "")))

    def dav_entries(self, path=None):
        endpoint = self.dav_url(path)
        headers = self.basic_headers(endpoint)
        headers.update({"Depth": "1", "Content-Type": "application/xml; charset=utf-8"})
        body = b'<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/><d:getcontenttype/><d:getcontentlength/><d:getetag/><d:getlastmodified/></d:prop></d:propfind>'
        try:
            raw, _, final = request_url(endpoint, "PROPFIND", headers, body)
        except MediaError as exc:
            if exc.status == 401:
                raise MediaError("WebDAV sign-in failed. Use Basic authentication or supply an Authorization header.", 401) from None
            raise
        tree = parse_xml(raw)
        if local_name(tree.tag) != "multistatus":
            raise MediaError("This URL did not return a WebDAV folder.")
        entries = []
        cover = None
        sidecars = {}
        current = unquote(urlsplit(final).path).rstrip("/")
        for response in tree:
            if local_name(response.tag) != "response":
                continue
            href = child_text(response, "href")
            try:
                target = http_url(urljoin(final, href))
                if origin(target) != origin(self.base):
                    continue
                target = with_base_query(target, self.base)
                raw_path = urlsplit(target).path
                self.dav_url(raw_path)
                decoded = unquote(raw_path).rstrip("/")
                if decoded == current or decoded.rsplit("/", 1)[0] != current:
                    continue
            except MediaError:
                continue
            prop = None
            for propstat in response:
                if local_name(propstat.tag) == "propstat" and re.search(r"\s2\d\d(?:\s|$)", child_text(propstat, "status")):
                    prop = child(propstat, "prop")
                    if prop is not None:
                        break
            if prop is None:
                continue
            resource = child(prop, "resourcetype")
            folder = resource is not None and any(local_name(x.tag) == "collection" for x in resource)
            if not folder:
                name = decoded.rsplit("/", 1)[-1]
                stem, dot, suffix = name.rpartition(".")
                if dot and "." + suffix.casefold() in self.dav_image_extensions:
                    image = item_id("dav-cover", raw_path)
                    sidecars.setdefault(stem, image)
                    if name.casefold() in self.dav_cover_names:
                        cover = cover or image
            kind = "folder" if folder else media_kind(raw_path, child_text(prop, "getcontenttype"))
            if not kind:
                continue
            identity = raw_path.rstrip("/") + ("/" if folder else "")
            entries.append({"id": item_id(kind, identity), "title": safe_label(child_text(prop, "displayname"), unquote(raw_path.rstrip("/").rsplit("/", 1)[-1])),
                            "kind": kind, "size": number(child_text(prop, "getcontentlength")), "_url": target})
            if kind == "audio":
                folder = raw_path.rsplit("/", 1)[0]
                entry = entries[-1]
                entry["folder"] = safe_label(unquote(folder.split("/")[-1]), "Unknown album")
                entry["folder_key"] = hashlib.sha256(folder.encode()).hexdigest()[:20]
                stamp = child_text(prop, "getetag") or child_text(prop, "getlastmodified") or ""
                entry["stamp"] = hashlib.sha256((str(entry["size"]) + stamp).encode()).hexdigest()[:20]
        for entry in entries:
            if entry["kind"] in {"audio", "video"}:
                stem = unquote(urlsplit(entry["_url"]).path).rsplit("/", 1)[-1].rpartition(".")[0]
                selected = sidecars.get(stem) or (cover if entry["kind"] == "audio" else None)
                if selected:
                    entry["cover"] = selected
        return sorted(entries, key=lambda x: (x["kind"] != "folder", x["title"].casefold()))

    dav_image_extensions = (".jpg", ".jpeg", ".png", ".webp")
    dav_cover_names = {stem + ext for ext in dav_image_extensions for stem in ("cover", "folder", "front")}

    def artwork(self, cover):
        ref = parse_id(cover, ("sub-cover", "jelly-cover", "dav-cover", "upnp-cover"))
        kind, identity = ref["k"], ref["i"]
        if self.type == "subsonic" and kind == "sub-cover":
            url = self.sub_url("getCoverArt", {"id": identity, "size": 192})
            headers = self.headers()
        elif self.type in {"jellyfin", "emby"} and kind == "jelly-cover" and re.fullmatch(r"[A-Za-z0-9_-]{1,128}", identity):
            url = append_url(self.base, "Items/" + identity + "/Images/Primary", {"maxWidth": 192, "maxHeight": 192})
            headers = self.jelly_header(self.jelly_login())
        elif self.type == "webdav" and kind == "dav-cover" and unquote(identity).casefold().endswith(self.dav_image_extensions):
            url = self.dav_url(identity)
            headers = self.basic_headers(url)
        elif self.type == "upnp" and kind == "upnp-cover":
            rows, _, _ = self.upnp_objects(identity, metadata=True, limit=1)
            art = rows[0].get("_cover") if rows else None
            if not art:
                raise MediaError("This UPnP item has no cover.")
            url = self.rewrite_upnp(urljoin(self.base, art))
            allowed = {origin(self.base)}
            if self.source.get("media_base_url"):
                allowed.add(origin(self.source["media_base_url"]))
            if origin(url) not in allowed:
                raise MediaError("The cover is outside the configured server.")
            headers = self.basic_headers(url)
        else:
            raise MediaError("This server does not supply that cover.")
        raw, _, _ = request_url(url, headers=headers, maximum=1024 * 1024)
        if raw.startswith(b"\xff\xd8\xff"):
            extension = "jpg"
        elif raw.startswith(b"\x89PNG\r\n\x1a\n"):
            extension = "png"
        elif raw.startswith(b"RIFF") and raw[8:12] == b"WEBP":
            extension = "webp"
        else:
            raise MediaError("The server did not return a supported cover image.")
        return {"cover": raw.hex(), "extension": extension}

    def dav_browse(self, container, query, offset, limit):
        ref = parse_id(container) if container else None
        if ref and ref["k"] != "folder":
            raise MediaError("This is not a WebDAV folder.")
        rows = self.dav_entries(ref["i"] if ref else None)
        if query:
            rows = [x for x in rows if query.casefold() in x["title"].casefold()]
        return self.slice_items([{k: v for k, v in x.items() if not k.startswith("_")} for x in rows], offset, limit)

    def rewrite_upnp(self, url):
        url = http_url(url)
        override = self.source.get("media_base_url")
        if override:
            p, base = urlsplit(url), urlsplit(override)
            path = base.path.rstrip("/") + "/" + p.path.lstrip("/")
            url = with_base_query(http_url(urlunsplit((base.scheme, base.netloc, path, p.query, ""))), override)
        return with_base_query(url, self.base) if origin(url) == origin(self.base) else url

    def upnp_service(self):
        if self.upnp_description is not None:
            return self.upnp_description
        raw, _, final = request_url(self.base, headers=self.basic_headers())
        tree = parse_xml(raw)
        root_base = descendant_text(tree, "URLBase") or final
        root_base = http_url(urljoin(final, root_base))
        for service in tree.iter():
            if local_name(service.tag) != "service":
                continue
            kind = child_text(service, "serviceType")
            if not re.fullmatch(r"urn:schemas-upnp-org:service:ContentDirectory:\d+", kind):
                continue
            control = child_text(service, "controlURL")
            if not control:
                continue
            endpoint = self.rewrite_upnp(urljoin(root_base, control))
            result = endpoint, kind, safe_label(descendant_text(tree, "friendlyName"), self.source["name"])
            self.upnp_description = result
            return result
        raise MediaError("This device does not advertise a UPnP ContentDirectory service.")

    def upnp_objects(self, identity, metadata=False, offset=0, limit=PAGE_SIZE):
        endpoint, service, _ = self.upnp_service()
        envelope = ET.Element("{http://schemas.xmlsoap.org/soap/envelope/}Envelope", {"{http://schemas.xmlsoap.org/soap/envelope/}encodingStyle": "http://schemas.xmlsoap.org/soap/encoding/"})
        body = ET.SubElement(envelope, "{http://schemas.xmlsoap.org/soap/envelope/}Body")
        action = ET.SubElement(body, "{" + service + "}Browse")
        fields = {"ObjectID": identity, "BrowseFlag": "BrowseMetadata" if metadata else "BrowseDirectChildren", "Filter": "*", "StartingIndex": str(offset), "RequestedCount": str(limit), "SortCriteria": ""}
        for key, value in fields.items():
            ET.SubElement(action, key).text = value
        headers = self.basic_headers(endpoint)
        headers.update({"Content-Type": 'text/xml; charset="utf-8"', "SOAPAction": '"' + service + '#Browse"'})
        raw, _, _ = request_url(endpoint, "POST", headers, ET.tostring(envelope, encoding="utf-8", xml_declaration=True))
        document = parse_xml(raw)
        if any(local_name(x.tag) == "Fault" for x in document.iter()):
            raise MediaError("The UPnP server could not browse this folder.")
        result = descendant_text(document, "Result")
        if not result:
            return [], 0, 0
        didl = parse_xml(result.encode("utf-8"))
        entries = []
        for entry in didl[:limit]:
            raw_id = entry.get("id")
            if raw_id is None:
                continue
            title = safe_label(child_text(entry, "title"))
            artwork = child_text(entry, "albumArtURI")
            cover = {"cover": item_id("upnp-cover", raw_id), "_cover": artwork} if artwork else {}
            if local_name(entry.tag) == "container":
                entries.append({"id": item_id("folder", raw_id), "title": title, "kind": "folder", **cover})
                continue
            resources = []
            for resource in entry:
                if local_name(resource.tag) != "res" or not resource.text:
                    continue
                protocol = resource.get("protocolInfo", "").split(":", 3)
                if protocol and protocol[0] not in {"http-get", "*"}:
                    continue
                try:
                    url = self.rewrite_upnp(urljoin(self.base, resource.text.strip()))
                except MediaError:
                    continue
                mime = protocol[2] if len(protocol) > 2 else ""
                if mime.lower().startswith(("image/", "text/")):
                    continue
                kind = media_kind(url, mime)
                klass = child_text(entry, "class").lower()
                kind = kind or ("audio" if "audioitem" in klass else "video" if "videoitem" in klass else None)
                if kind not in {"audio", "video", "playlist"}:
                    continue
                conversion = protocol[3] if len(protocol) > 3 else ""
                score = ("DLNA.ORG_CI=1" not in conversion, number(resource.get("bitrate")), number(resource.get("size")))
                resources.append((score, {"id": item_id(kind, raw_id), "title": title, "kind": kind, "_url": url,
                                          "artist": safe_label(child_text(entry, "artist"), ""), "album": safe_label(child_text(entry, "album"), ""),
                                          "duration": duration(resource.get("duration")), "size": number(resource.get("size")), **cover}))
            if resources:
                entries.append(max(resources, key=lambda value: value[0])[1])
        count = min(int(number(descendant_text(document, "NumberReturned"), len(didl))), limit)
        total = int(number(descendant_text(document, "TotalMatches"), 0))
        return entries, count, total

    def upnp_browse(self, container, query, offset, limit):
        identity = "0"
        if container:
            ref = parse_id(container)
            if ref["k"] != "folder":
                raise MediaError("This is not a UPnP folder.")
            identity = ref["i"]
        rows, count, total = self.upnp_objects(identity, offset=offset, limit=limit)
        if query:
            rows = [x for x in rows if query.casefold() in x["title"].casefold()]
        return {"items": [{k: v for k, v in x.items() if not k.startswith("_")} for x in rows], "offset": offset, "total": total,
                "next_offset": offset + count if count and (total == 0 or offset + count < total) else None,
                "search_scope": "page" if query else None}

    @staticmethod
    def http_identity(url):
        parsed = urlsplit(url)
        query = urlencode([(k, v) for k, v in parse_qsl(parsed.query, keep_blank_values=True) if not SENSITIVE_QUERY.search(k)])
        value = urlunsplit((parsed.scheme, parsed.netloc, parsed.path, query, ""))
        return hashlib.sha256(value.encode("utf-8")).hexdigest()[:40]

    def read_playlist(self, parent):
        raw, _, final = request_url(parent["url"], headers=parent.get("headers"))
        try:
            content = raw.decode("utf-8-sig")
        except UnicodeError:
            content = raw.decode("cp1252", errors="replace")
        if re.search(r"(?m)^[ \t]*#EXT-X-[A-Z0-9-]+(?::|\s*$)", content):
            return True, []
        candidates = []
        if re.search(r"^\s*\[playlist\]", content, re.I):
            files, titles, lengths = {}, {}, {}
            for line in content.splitlines():
                match = re.match(r"\s*(File|Title|Length)(\d+)\s*=(.*)$", line, re.I)
                if match:
                    destination = {"file": files, "title": titles, "length": lengths}[match[1].lower()]
                    destination[int(match[2])] = match[3].strip()
            candidates = [(files[key], titles.get(key), lengths.get(key)) for key in sorted(files)]
        else:
            title, length = None, None
            for line in content.splitlines():
                line = line.strip()
                if line.startswith("#EXTINF:"):
                    info, _, title = line[len("#EXTINF:"):].partition(",")
                    length = info.split(" ", 1)[0]
                elif line and not line.startswith("#"):
                    candidates.append((line, title, length))
                    title, length = None, None
        entries, seen = [], set()
        for value, title, length in candidates[:10000]:
            try:
                target = http_url(urljoin(final, value))
            except MediaError:
                continue
            if self.type == "webdav" and origin(target) == origin(self.base):
                target = with_base_query(target, self.base)
            if self.source.get("media_base_url") and origin(target) == origin(self.source["media_base_url"]):
                target = with_base_query(target, self.source["media_base_url"])
            identity = self.http_identity(target)
            if identity in seen:
                continue
            seen.add(identity)
            title = safe_label(title, unquote(urlsplit(target).path.rstrip("/").rsplit("/", 1)[-1]) or "Stream")
            inherited = dict(parent.get("headers") or {}) if origin(target) == origin(parent["url"]) else self.basic_headers(target)
            entries.append({"_identity": identity, "title": title, "kind": media_kind(target, default="audio"),
                            "duration": duration(length), "_url": target, "_headers": inherited})
        return False, entries

    def http_entries(self):
        kind = media_kind(self.base)
        if kind != "playlist":
            return [{"id": item_id("http", "direct"), "title": self.source["name"], "kind": kind or "video", "_url": self.base}]
        hls, entries = self.read_playlist({"url": self.base, "headers": self.basic_headers()})
        if hls:
            return [{"id": item_id("http", "direct"), "title": self.source["name"], "kind": "video", "_url": self.base, "_hls": True}]
        for entry in entries:
            entry["id"] = item_id("http", entry["_identity"])
        return entries

    @staticmethod
    def playlist_depth(identifier):
        depth = 0
        ref = parse_id(identifier)
        while ref["k"] == "playlist-entry":
            depth += 1
            if depth > 4 or not isinstance(ref.get("p"), str):
                raise MediaError("This playlist is nested too deeply. Add the inner playlist as a separate source.")
            ref = parse_id(ref["p"])
        return depth

    def playlist_browse(self, container, query, offset, limit):
        if self.playlist_depth(container) >= 4:
            raise MediaError("This playlist is nested too deeply. Add the inner playlist as a separate source.")
        parent = self.resolve_item(container)
        if parent.get("kind") != "playlist" and media_kind(parent["url"]) != "playlist":
            raise MediaError("Choose a playlist to browse.")
        hls, entries = self.read_playlist(parent)
        if hls:
            items = [{"id": container, "title": parent["title"], "kind": "video", "duration": parent.get("duration", 0)}]
        else:
            items = [{"id": item_id("playlist-entry", row["_identity"], container),
                      **{k: v for k, v in row.items() if not k.startswith("_")}} for row in entries]
        if query:
            items = [item for item in items if query.casefold() in item["title"].casefold()]
        return {**self.slice_items(items, offset, limit), "search_scope": "playlist"}

    def browse(self, container, query, offset, limit):
        if container:
            ref = parse_id(container)
            if ref["k"] in {"playlist", "playlist-entry"} or self.type == "http" and ref["k"] == "http":
                return self.playlist_browse(container, query, offset, limit)
        if self.type == "subsonic":
            return self.sub_browse(container, query, offset, limit)
        if self.type in {"jellyfin", "emby"}:
            return self.jelly_browse(container, query, offset, limit)
        if self.type == "webdav":
            return self.dav_browse(container, query, offset, limit)
        if self.type == "upnp":
            return self.upnp_browse(container, query, offset, limit)
        rows = self.http_entries()
        if query:
            rows = [x for x in rows if query.casefold() in x["title"].casefold()]
        return self.slice_items([{k: v for k, v in x.items() if not k.startswith("_")} for x in rows], offset, limit)

    def test(self):
        if self.type == "subsonic":
            self.sub("ping")
        elif self.type in {"jellyfin", "emby"}:
            self.jelly_browse(None, "", 0, 1)
        elif self.type == "webdav":
            self.dav_entries()
        elif self.type == "upnp":
            self.upnp_service()
        else:
            try:
                request_url(self.base, "HEAD", self.basic_headers(), maximum=1)
            except MediaError as exc:
                if exc.status not in {405, 501}:
                    raise
                headers = self.basic_headers()
                headers["Range"] = "bytes=0-0"
                request_url(self.base, "GET", headers, maximum=1024)
        return {"message": "Connected", "source": public_source(self.source)}

    def resolve_item(self, identifier, depth=0):
        if depth > 4:
            raise MediaError("This playlist is nested too deeply. Add the inner playlist as a separate source.")
        ref = parse_id(identifier)
        identity, kind = ref["i"], ref["k"]
        if kind == "playlist-entry":
            if not isinstance(ref.get("p"), str):
                raise MediaError("This playlist item is invalid. Refresh the source.")
            parent = self.resolve_item(ref["p"], depth + 1)
            if parent.get("kind") != "playlist" and media_kind(parent["url"]) != "playlist":
                raise MediaError("This playlist is no longer available. Refresh the source.")
            hls, entries = self.read_playlist(parent)
            found = next((entry for entry in entries if entry["_identity"] == identity), None) if not hls else None
            if not found:
                raise MediaError("This item is no longer in the playlist. Refresh the source.")
            return {"id": identifier, **{key: value for key, value in found.items() if not key.startswith("_")},
                    "url": found["_url"], "headers": found["_headers"]}
        if self.type == "subsonic":
            if kind != "song":
                raise MediaError("Choose a track or video to play.")
            data = self.sub("getSong", {"id": identity}).get("song")
            item = self.sub_item(data)
            if item is None:
                raise MediaError("This track is no longer available on the server.")
            return {**item, "url": self.sub_url("stream", {"id": identity, "format": "raw", "maxBitRate": 0}), "headers": self.headers()}
        if self.type in {"jellyfin", "emby"}:
            if kind not in {"audio", "video"}:
                raise MediaError("Choose a track or video to play.")
            user = self.jelly_user()
            params = {"UserId": user}
            if self.type == "emby" and user:
                entry = self.jelly("Users/" + quote(user, safe="") + "/Items/" + quote(identity, safe=""))
            else:
                result = self.jelly("Items", {"Ids": identity, "Limit": 1, "UserId": user, "Fields": "MediaSources"})
                entries = result.get("Items", []) if isinstance(result, dict) else []
                entry = next((x for x in entries if isinstance(x, dict) and x.get("Id") == identity), {})
            item = self.jelly_item(entry)
            if not item or item["kind"] == "folder":
                raise MediaError("This item is no longer available to play.")
            info = self.jelly("Items/" + quote(identity, safe="") + "/PlaybackInfo", params)
            sources = info.get("MediaSources") if isinstance(info, dict) else None
            if not isinstance(sources, list) or not sources:
                sources = entry.get("MediaSources") or [{}]
            media = next((x for x in sources if isinstance(x, dict) and x.get("SupportsDirectPlay")), sources[0])
            parameters = {"Static": "true", "MediaSourceId": media.get("Id"), "PlaySessionId": info.get("PlaySessionId") if isinstance(info, dict) else None}
            endpoint = ("Audio/" if item["kind"] == "audio" else "Videos/") + quote(identity, safe="") + "/stream"
            return {**item, "url": append_url(self.base, endpoint, parameters), "headers": self.jelly_header(self.jelly_login())}
        if self.type == "webdav":
            if kind not in {"audio", "video", "playlist"}:
                raise MediaError("Choose a media file to play.")
            self.dav_url(identity)
            parent = identity.rstrip("/").rsplit("/", 1)[0] + "/"
            rows = self.dav_entries(parent)
            found = next((x for x in rows if x["id"] == identifier), None)
            if not found:
                raise MediaError("This file is no longer available in the WebDAV folder.")
            target = found.pop("_url")
            return {**found, "url": target, "headers": self.basic_headers(target)}
        if self.type == "upnp":
            if kind not in {"audio", "video", "playlist"}:
                raise MediaError("Choose a media file to play.")
            rows, _, _ = self.upnp_objects(identity, metadata=True)
            found = next((x for x in rows if parse_id(x["id"])["i"] == identity and "_url" in x), None)
            if not found:
                raise MediaError("The UPnP server did not return a playable HTTP resource.")
            target = found.pop("_url")
            return {**found, "url": target, "headers": self.basic_headers(target)}
        if kind != "http":
            raise MediaError("This stream is no longer available. Refresh the source.")
        found = next((x for x in self.http_entries() if x["id"] == identifier), None)
        if not found:
            raise MediaError("This stream is no longer in the playlist. Refresh the source.")
        target = found.pop("_url")
        return {**found, "url": target, "headers": found.get("_headers", self.basic_headers(target))}

    def resolve(self, identifier):
        result = self.resolve_item(identifier)
        if not result.get("_hls") and (result.get("kind") == "playlist" or media_kind(result["url"]) == "playlist"):
            hls, _ = self.read_playlist(result)
            if not hls:
                raise MediaError("Open this playlist in Media servers and choose a track to play.")
            result["kind"] = "video"
        return {key: value for key, value in result.items() if not key.startswith("_")}


def flac_tags(stream):
    # Read metadata blocks only. Stop at the first comment block, before
    # padding, embedded covers and audio in typical FLAC files.
    remaining = 65536

    def take(n):
        nonlocal remaining
        if n > remaining:
            raise ValueError()
        remaining -= n
        data = stream.read(n)
        if len(data) != n:
            raise ValueError()
        return data

    if take(4) != b"fLaC":
        return {}
    for _ in range(32):
        header = take(4)
        size = int.from_bytes(header[1:], "big")
        if (header[0] & 127) == 4:
            import io
            block = take(size)
            stream = io.BytesIO(block)
            remaining = size

            def integer():
                return int.from_bytes(take(4), "little")

            take(integer())
            tags = {}
            for _ in range(min(integer(), 512)):
                key, _, value = take(integer()).decode("utf-8", "replace").partition("=")
                key = key.lower().replace(" ", "")
                value = safe_label(value, "")
                if value and key in ("title", "artist", "album", "albumartist"):
                    tags.setdefault(key, value)
                elif key in ("tracknumber", "discnumber"):
                    n = number(value.split("/")[0])
                    if 0 < n < 10000:
                        tags[key[:-6]] = int(n)
            return tags
        if header[0] & 128:
            break
        take(size)
    return {}


def dav_tags(client, ids):
    from concurrent.futures import ThreadPoolExecutor
    if client.type != "webdav" or not isinstance(ids, list) or len(ids) > 48:
        raise MediaError("Invalid WebDAV metadata request.")
    deadline = time.monotonic() + 24

    if not ids:
        return {"items": []}
    paths = [parse_id(identifier, ("audio",))["i"] for identifier in ids]
    parent = paths[0].rsplit("/", 1)[0] + "/"
    for path in paths:
        client.dav_url(path)
        if path.rsplit("/", 1)[0] + "/" != parent:
            raise MediaError("Choose one WebDAV folder at a time.")
    targets = {entry["id"]: entry for entry in client.dav_entries(parent) if entry["kind"] == "audio"}

    def read(identifier):
        entry = targets.get(identifier)
        if not entry:
            return None
        url = entry["_url"]
        row = {"id": identifier, "stamp": entry["stamp"]}
        if not unquote(urlsplit(url).path).lower().endswith(".flac"):
            return row
        if time.monotonic() >= deadline:
            return None
        try:
            headers = {**client.basic_headers(url), "Range": "bytes=0-65535", "Accept-Encoding": "identity"}
            with media_opener(url, RestrictedRedirect()).open(Request(url, headers=headers), timeout=5) as response:
                row.update(flac_tags(response))
        except (URLError, OSError, http.client.HTTPException):
            return None
        except ValueError:
            pass
        return row

    with ThreadPoolExecutor(max_workers=4) as pool:
        return {"items": [row for row in pool.map(read, ids) if row]}


def library_items(client, container):
    pending = deque([(container, 0)])
    folders = {container}
    items = {}
    metadata = ("id", "title", "kind", "artist", "album", "album_id", "albumartist", "cover", "duration", "track", "disc", "folder", "folder_key", "stamp")
    budget = (11 if client.type in {"jellyfin", "emby"} else 7) * 1024 * 1024
    deadline = time.monotonic() + 90
    pages = 0
    while pending:
        if pages >= 4096 or time.monotonic() >= deadline:
            return {"items": list(items.values()), "limited": True}
        node, offset = pending.popleft()
        if node and client.type == "jellyfin":
            result = client.jelly_browse(node, "", offset, 200, importing=True)
        else:
            result = client.browse(node, "", offset, 200)
        pages += 1
        for item in result["items"]:
            key = item["id"]
            kind = item["kind"]
            if kind in {"audio", "video"} and key not in items:
                record = {field: item[field] for field in metadata if field in item}
                budget -= len(json.dumps(record, ensure_ascii=True)) + 2
                if budget < 0 or len(items) >= 20000:
                    return {"items": list(items.values()), "limited": True}
                items[key] = record
            elif kind == "folder" and key not in folders:
                folders.add(key)
                pending.append((key, 0))
        following = result.get("next_offset")
        if type(following) is int and following > offset and following <= 100000000:
            pending.appendleft((node, following))
    return {"items": list(items.values()), "limited": False}


def download_item(client, identifier, destination):
    folder = Path(text(destination, 4096, False))
    if not folder.is_absolute() or not folder.is_dir():
        raise MediaError("Choose an existing download folder.")
    media = client.resolve(identifier)
    if media.get("kind") not in {"audio", "video"}:
        raise MediaError("Choose an audio or video file to download.")
    url = media["url"]
    request = Request(url, headers={"User-Agent": "Kairo/0.6", **media.get("headers", {})})
    with media_opener(request.full_url, RestrictedRedirect()).open(request, timeout=TIMEOUT) as response:
        mime = response.headers.get_content_type()
        if mime.startswith("text/") or mime in {"application/json", "application/dash+xml",
                                                "application/vnd.apple.mpegurl", "application/x-mpegurl"}:
            raise MediaError("This server did not send a downloadable media file.")
        advertised = response.headers.get_filename()
        path_extension = Path(unquote(urlsplit(response.geturl()).path)).suffix
        ext = path_extension if media_kind("file"+path_extension) in {"audio", "video"} else mimetypes.guess_extension(mime)
        title = advertised or media.get("title") or "Media"
        title = re.sub(r'[<>:"/\\|?*\x00-\x1f\x7f]', "_", title).strip(" .") or "Media"
        stem, suffix = os.path.splitext(title)
        if media_kind("file"+suffix) in {"audio", "video"}:
            title, ext = stem, suffix
        if re.fullmatch(r"(?:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\..*)?", title, re.I):
            title = "Media " + title
        title = title[:120].rstrip(" .") or "Media"
        ext = ext if ext and re.fullmatch(r"\.[A-Za-z0-9]{1,8}", ext) else ""
        expected = response.headers.get("Content-Length")
        with tempfile.NamedTemporaryFile(dir=folder, prefix=".kairo-download-", suffix=".part", delete=False) as stream:
            temporary = Path(stream.name)
            try:
                shutil.copyfileobj(response, stream, length=256*1024)
                size = stream.tell()
                stream.close()
                if not size or expected is not None and size != int(expected):
                    raise MediaError("The server stopped before the download completed.")
                for number in range(1, 10001):
                    target = folder / (title + (f" ({number})" if number>1 else "") + ext)
                    try:
                        with target.open("xb"):
                            pass
                    except FileExistsError:
                        continue
                    try:
                        os.replace(temporary, target)
                    except OSError:
                        target.unlink(missing_ok=True)
                        raise
                    return {"name": target.name, "size": size}
                raise MediaError("Too many files with that name in the download folder.")
            finally:
                stream.close()
                temporary.unlink(missing_ok=True)


def ssdp_interfaces():
    try:
        addresses = socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET, socket.SOCK_DGRAM)
    except OSError:
        return []
    names = {entry[4][0] for entry in addresses}
    return sorted(name for name in names if not ipaddress.IPv4Address(name).is_loopback)[:16]


def ssdp_description(location):
    parts = urlsplit(location)
    connection_type = http.client.HTTPSConnection if parts.scheme == "https" else http.client.HTTPConnection
    connection = connection_type(parts.hostname, parts.port, timeout=1)
    try:
        connection.request("GET", parts.path + ("?" + parts.query if parts.query else ""))
        response = connection.getresponse()
        if response.status != 200:
            return None
        payload = response.read(256 * 1024 + 1)
        if len(payload) > 256 * 1024:
            return None
        tree = parse_xml(payload)
        for device in tree.iter():
            if local_name(device.tag) != "device":
                continue
            services = next((node for node in device if local_name(node.tag) == "serviceList"), None)
            if services is not None and any(
                    re.fullmatch(r"urn:schemas-upnp-org:service:ContentDirectory:[0-9]+",
                                 child_text(service, "serviceType")) for service in services):
                return safe_label(child_text(device, "friendlyName"), "UPnP · " + parts.hostname), child_text(device, "UDN")
    except (MediaError, OSError, ValueError, http.client.HTTPException):
        return None
    finally:
        connection.close()


def ssdp_locations(timeout, interfaces):
    searches = ("urn:schemas-upnp-org:device:MediaServer:1",
                "urn:schemas-upnp-org:service:ContentDirectory:1", "ssdp:all")
    locations = {}
    with selectors.DefaultSelector() as ready:
        for interface in ["0.0.0.0", "127.0.0.1", *interfaces]:
            connection = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
            try:
                connection.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
                connection.bind((interface, 0))
                if interface not in {"0.0.0.0", "127.0.0.1"}:
                    connection.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(interface))
                destination = ("127.0.0.1", SSDP_GROUP[1]) if interface == "127.0.0.1" else SSDP_GROUP
                address = f"{destination[0]}:{destination[1]}"
                for target in searches:
                    message = (f"M-SEARCH * HTTP/1.1\r\nHOST: {address}\r\n"
                               'MAN: "ssdp:discover"\r\nMX: 2\r\n'
                               f"ST: {target}\r\n\r\n").encode("ascii")
                    connection.sendto(message, destination)
                ready.register(connection, selectors.EVENT_READ)
            except OSError:
                connection.close()
        try:
            if not ready.get_map():
                raise MediaError("UPnP discovery is unavailable on this network. Add the device-description URL manually.")
            deadline = time.monotonic() + min(max(float(timeout), 0.25), 4)
            while len(locations) < 32 and time.monotonic() < deadline:
                for key, _ in ready.select(max(0, deadline - time.monotonic())):
                    try:
                        packet, address = key.fileobj.recvfrom(8192)
                    except OSError:
                        continue
                    lines = packet.decode("iso-8859-1").splitlines()
                    if not lines or not re.fullmatch(r"HTTP/1\.[01] +200(?: +.*)?", lines[0].strip(), re.I):
                        continue
                    headers = {}
                    for line in lines[1:]:
                        field, _, value = line.partition(":")
                        headers[field.strip().lower()] = value.strip()
                    target = headers.get("st", "").casefold()
                    media = bool(re.fullmatch(r"urn:schemas-upnp-org:(?:device:mediaserver|service:contentdirectory):[0-9]+", target))
                    if not media and target not in {"upnp:rootdevice", "ssdp:all"} and not target.startswith("uuid:"):
                        continue
                    try:
                        location = http_url(headers.get("location", ""))
                    except MediaError:
                        continue
                    # Probe device descriptions on the responding address only.
                    host = urlsplit(location).hostname
                    if host != address[0] and not (host == "localhost" and ipaddress.ip_address(address[0]).is_loopback):
                        continue
                    locations[location] = locations.get(location, False) or media
        finally:
            for key in list(ready.get_map().values()):
                key.fileobj.close()
    return locations


def discover(timeout=2.5):
    locations = ssdp_locations(timeout, ssdp_interfaces())
    ranked = sorted(locations, key=lambda url: (urlsplit(url).hostname not in {"127.0.0.1", "localhost"},
                                                 not locations[url], url))
    with ThreadPoolExecutor(max_workers=8) as pool:
        descriptions = dict(zip(ranked[:16], pool.map(ssdp_description, ranked[:16])))
    sources = []
    seen = set()
    for url in ranked:
        description = descriptions.get(url)
        if not description and not locations[url]:
            continue
        name, udn = description or ("UPnP · " + urlsplit(url).hostname, "")
        if udn and udn.casefold() in seen:
            continue
        if udn:
            seen.add(udn.casefold())
        sources.append({"name": name, "type": "upnp", "url": url})
    return {"sources": sources, "message": "Choose a server, or add its device-description URL manually."}


def handle_request(request):
    try:
        if not isinstance(request, dict):
            raise MediaError("Invalid media-server request.")
        action = request.get("action")
        if action == "discover":
            return {"ok": True, **discover(request.get("timeout", 2.5))}
        store = Store(request.get("config_dir"))
        if action == "list":
            return {"ok": True, "sources": [public_source(s) for s in store.snapshot()["sources"]]}
        if action == "save":
            draft = request.get("source")
            def save(data):
                old = saved_source(data, draft["id"]) if isinstance(draft, dict) and draft.get("id") else None
                source = validate_source(draft, old)
                if old:
                    data["sources"][data["sources"].index(old)] = source
                else:
                    if len(data["sources"]) >= MAX_SOURCES:
                        raise MediaError("Remove an unused connection before adding another server.")
                    data["sources"].append(source)
                return public_source(source)
            return {"ok": True, "source": store.update(save)}
        if action == "delete":
            def remove(data):
                source = saved_source(data, request.get("source_id"))
                data["sources"].remove(source)
            store.update(remove)
            return {"ok": True}
        data = store.snapshot()
        if action == "test" and isinstance(request.get("source"), dict):
            draft = request["source"]
            old = saved_source(data, draft["id"]) if draft.get("id") else None
            source = validate_source(draft, old)
            persisted = False
        else:
            source = dict(saved_source(data, request.get("source_id")))
            persisted = True
        fingerprint = source_fingerprint(source)
        client = Client(source)
        if action == "test":
            result = client.test()
        elif action in {"browse", "search"}:
            query = text(request.get("query") or "", 512).strip()
            offset = max(0, min(int(request.get("offset", 0)), 100000000))
            limit = max(1, min(int(request.get("limit", PAGE_SIZE)), 200))
            result = client.browse(request.get("container"), query, offset, limit)
        elif action == "dav-tags":
            result = dav_tags(client, request.get("ids"))
        elif action == "library-items":
            result = library_items(client, request.get("container"))
        elif action == "download":
            result = download_item(client, request.get("item_id"), request.get("destination"))
        elif action == "resolve":
            result = client.resolve(request.get("item_id"))
        elif action == "artwork":
            result = client.artwork(request.get("cover_id"))
        else:
            raise MediaError("Unsupported media-server action.")
        if persisted and client.session_changed:
            def update_session(latest):
                current = next((s for s in latest["sources"] if s.get("id") == source["id"]), None)
                if current and source_fingerprint(current) == fingerprint:
                    for key in ("_token", "_user_id", "_key_user_checked"):
                        if key in source:
                            current[key] = source[key]
            store.update(update_session)
        return {"ok": True, **result}
    except MediaError as exc:
        if exc.status in AUTH_HTTP_STATUSES:
            return {"ok": False, "error": AUTH_ERROR, "http_status": exc.status}
        return {"ok": False, "error": str(exc)}
    except (OSError, ValueError, TypeError, KeyError, OverflowError, AttributeError, http.client.HTTPException) as exc:
        # Streaming downloads bypass request_url.
        reason = exc.reason if isinstance(exc, URLError) else exc
        if isinstance(reason, ssl.SSLCertVerificationError):
            return {"ok": False, "error": certificate_error(reason)}
        return {"ok": False, "error": "The media-server request could not be completed. Check the connection and try again."}

