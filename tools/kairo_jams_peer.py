#!/usr/bin/env python3
"""Manage a single loopback Jam and its Iroh transport for the player."""
import argparse
import base64
import binascii
from contextlib import ExitStack, contextmanager
import ctypes
from functools import lru_cache
import hashlib
import json
import os
from pathlib import Path
from queue import Empty, SimpleQueue
import re
import secrets
import signal
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

if __package__:
    from .kairo_jam_relay import PEER_ROOM, Relay
    from .kairo_transfers import Library, Transfers
else:
    from kairo_jam_relay import PEER_ROOM, Relay
    from kairo_transfers import Library, Transfers

TICKET = re.compile(r"endpoint[a-z0-9]{25,2040}")
INVITE = re.compile(r"KJ2-([A-Za-z0-9_-]{66,96})")
RELAY = re.compile(rb"https://([a-z0-9-]{1,24})\.relay\.n0\.iroh\.link\./")
WIN = sys.platform == "win32"


def make_invite(short_ticket, guest):
    """Pack the endpoint public key, relay region and 128-bit guest key."""
    encoded = short_ticket.removeprefix("endpoint").upper()
    try:
        ticket = base64.b32decode(encoded + "=" * (-len(encoded) % 8))
    except (ValueError, binascii.Error):
        return None
    relay = RELAY.fullmatch(ticket[36:])
    if not (len(ticket) >= 37 and relay and ticket[0] == 0 and ticket[33:35] == b"\x01\x00"
            and ticket[35] == len(ticket) - 36):
        return None
    if not isinstance(guest, str) or not re.fullmatch(r"[A-Za-z0-9_-]{22}", guest):
        return None
    try:
        key = base64.urlsafe_b64decode(guest + "=" * (-len(guest) % 4))
    except (ValueError, binascii.Error):
        return None
    if len(key) != 16:
        return None
    data = ticket[1:33] + key + relay[1]
    return "KJ2-" + base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def expand_invite(invite):
    match = INVITE.fullmatch(invite)
    if not match:
        return None
    value = match[1]
    try:
        data = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
    except (ValueError, binascii.Error):
        return None
    if base64.urlsafe_b64encode(data).decode("ascii").rstrip("=") != value:
        return None
    region, identity, key = data[48:], data[:32], data[32:48]
    if not re.fullmatch(rb"[a-z0-9-]{1,24}", region):
        return None
    relay = b"https://" + region + b".relay.n0.iroh.link./"
    raw = b"\x00" + identity + bytes((1, 0, len(relay))) + relay
    ticket = "endpoint" + base64.b32encode(raw).decode("ascii").lower().rstrip("=")
    guest = base64.urlsafe_b64encode(key).decode("ascii").rstrip("=")
    return ticket, guest


@contextmanager
def owner_watch(pid):
    if WIN:
        from ctypes import wintypes

        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        kernel.WaitForSingleObject.restype = wintypes.DWORD
        kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        owner = kernel.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
        if not owner:
            raise OSError("Player is no longer available")
        try:
            yield lambda: kernel.WaitForSingleObject(owner, 0) == 258  # WAIT_TIMEOUT
        finally:
            kernel.CloseHandle(owner)
    else:
        def alive():
            try:
                os.kill(pid, 0)
                return True
            except ProcessLookupError:
                return False

        yield alive


@contextmanager
def run_server(server):
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield server.server_port
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


def digest(file):
    checksum = hashlib.sha256()
    with file.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


@lru_cache(maxsize=1)
def binary_path():
    override = os.environ.get("KAIRO_JAMS_DUMBPIPE")
    if override:
        return Path(override)
    bundle_dir = getattr(sys, "_MEIPASS", None)
    root = Path(bundle_dir) if bundle_dir else Path(__file__).parent
    bundled = root / ("dumbpipe.exe" if WIN else "dumbpipe")
    local = os.environ.get("LOCALAPPDATA")
    if not WIN or not bundle_dir or not local or not bundled.is_file():
        return bundled
    expected = digest(bundled)
    directory = Path(local) / "KAIRO" / "transports" / expected
    directory.mkdir(parents=True, exist_ok=True)
    installed = directory / bundled.name
    if installed.is_file() and digest(installed) == expected:
        return installed
    with tempfile.NamedTemporaryFile(dir=directory, suffix=".tmp", delete=False) as stream:
        pending = Path(stream.name)
        try:
            with bundled.open("rb") as source:
                shutil.copyfileobj(source, stream)
            stream.close()
            try:
                os.replace(pending, installed)
            except PermissionError:
                # A parallel launch may have installed and already opened it.
                if not installed.is_file() or digest(installed) != expected:
                    raise
        finally:
            pending.unlink(missing_ok=True)
    return installed


class WindowsJob:
    """Keep the network child tied to the helper even if the helper is killed."""
    def __init__(self):
        from ctypes import wintypes

        class BasicLimits(ctypes.Structure):
            _fields_ = [
                ("user_process_time", ctypes.c_int64), ("user_job_time", ctypes.c_int64),
                ("limit_flags", wintypes.DWORD), ("min_working_set", ctypes.c_size_t),
                ("max_working_set", ctypes.c_size_t), ("process_limit", wintypes.DWORD),
                ("affinity", ctypes.c_size_t), ("priority", wintypes.DWORD),
                ("scheduling", wintypes.DWORD),
            ]

        class ExtendedLimits(ctypes.Structure):
            _fields_ = [
                ("basic", BasicLimits), ("io", ctypes.c_uint64 * 6),
                ("process_memory", ctypes.c_size_t), ("job_memory", ctypes.c_size_t),
                ("peak_process_memory", ctypes.c_size_t), ("peak_job_memory", ctypes.c_size_t),
            ]

        self.kernel = kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.CreateJobObjectW.argtypes = (ctypes.c_void_p, wintypes.LPCWSTR)
        kernel.CreateJobObjectW.restype = wintypes.HANDLE
        kernel.SetInformationJobObject.argtypes = (
            wintypes.HANDLE, wintypes.INT, ctypes.c_void_p, wintypes.DWORD,
        )
        kernel.AssignProcessToJobObject.argtypes = (wintypes.HANDLE, wintypes.HANDLE)
        kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        self.job = kernel.CreateJobObjectW(None, None)
        if not self.job:
            raise ctypes.WinError(ctypes.get_last_error())
        limits = ExtendedLimits()
        limits.basic.limit_flags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if not kernel.SetInformationJobObject(self.job, 9, ctypes.byref(limits), ctypes.sizeof(limits)):
            error = ctypes.get_last_error()
            self.close()
            raise ctypes.WinError(error)

    def add(self, pid):
        child = self.kernel.OpenProcess(0x0101, False, pid)  # PROCESS_SET_QUOTA | PROCESS_TERMINATE
        if not child:
            raise ctypes.WinError(ctypes.get_last_error())
        try:
            if not self.kernel.AssignProcessToJobObject(self.job, child):
                raise ctypes.WinError(ctypes.get_last_error())
        finally:
            self.kernel.CloseHandle(child)

    def close(self):
        self.kernel.CloseHandle(self.job)


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(2)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(2)


class TransportEvents(SimpleQueue):
    route = None

    def observe(self, line):
        # Only selection events describe the active path. Ignore candidates,
        # backups and previous paths. Do not persist tickets or raw traces.
        if "iroh::_events::path::selected" in line:
            clean = re.sub(r"\x1b\[[0-9;]*m", "", line)
            match = re.search(r"\bnetwork_path=(Ip|Relay)\(", clean)
            self.route = {"Ip": "Direct", "Relay": "Relayed"}[match[1]] if match else None
        elif match := TICKET.search(line):
            self.put(match[0])


@contextmanager
def pipe(args, key=None):
    env = os.environ.copy()
    env["RUST_LOG"] = "iroh::_events::path::selected=debug"
    if key:
        env["IROH_SECRET"] = key
    else:
        env.pop("IROH_SECRET", None)
    # Relay-only mode avoids public-interface listeners. Keep Iroh's direct
    # routing available by default for sustained media transfers.
    if WIN and os.environ.get("KAIRO_JAMS_DIRECT") == "0":
        args = [args[0], "--ipv4-addr", "127.0.0.1:0", "--ipv6-addr", "[::1]:0", *args[1:]]
    job = WindowsJob() if WIN else None
    proc = None
    try:
        proc = subprocess.Popen(
            [str(binary_path()), *args], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace",
            creationflags=subprocess.CREATE_NO_WINDOW if WIN else 0,
        )
        if job:
            job.add(proc.pid)
        tickets = TransportEvents()

        def drain():
            with proc.stderr:
                for line in proc.stderr:
                    tickets.observe(line)

        reader = threading.Thread(target=drain, daemon=True)
        reader.start()
        yield proc, tickets
    finally:
        if proc:
            stop(proc)
        if job:
            job.close()


def local_ready(port):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=.15):
            return True
    except OSError:
        return False


def free_port():
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        return reservation.getsockname()[1]


def marker(path, data):
    staging = path.with_suffix(".tmp")
    with staging.open("x", encoding="utf-8") as file:
        json.dump(data, file)
    try:
        os.replace(staging, path)
    finally:
        staging.unlink(missing_ok=True)


def supervise(args, cancelled, status, stop_file, owner_alive):
    args.transfers = None
    try:
        run_transport(args, cancelled, status, stop_file, owner_alive)
    finally:
        if args.transfers:
            args.transfers.close()


def run_transport(args, cancelled, status, stop_file, owner_alive):
    initial_deadline = time.monotonic() + 20
    if args.role == "host":
        with Relay(("127.0.0.1", 0)) as owner, Relay(("127.0.0.1", 0), guest_of=owner) as guest:
            owner.library = guest.library = Library()
            with run_server(owner) as port, run_server(guest) as forwarded:
                serve_pipe(["listen-tcp", "--host", f"127.0.0.1:{forwarded}", "--verbose"], port, args,
                           stop_file, cancelled, status, owner_alive, initial_deadline, owner=owner)
    else:
        port = free_port()
        compact = expand_invite(args.ticket)
        ticket, guest = compact if compact else (args.ticket, None)
        serve_pipe(["connect-tcp", "--addr", f"127.0.0.1:{port}", ticket], port, args,
                   stop_file, cancelled, status, owner_alive, initial_deadline, guest=guest)


def serve_pipe(command, port, args, stop_file, cancelled, status, owner_alive, initial_deadline,
               *, owner=None, guest=None):
    room_key = secrets.token_hex(32) if args.role == "host" else None
    announced = False
    stopping = lambda: cancelled.is_set() or stop_file.exists() or not owner_alive()
    while not stopping():
        with pipe(command, room_key) as (proc, tickets):
            full_ticket = None
            while proc.poll() is None and not stopping():
                if not announced:
                    if args.role == "host":
                        try:
                            ticket = tickets.get_nowait()
                        except Empty:
                            ticket = None
                        if ticket:
                            if full_ticket is None:
                                full_ticket = ticket
                            else:
                                owner.peer_invite = lambda key, short=ticket: make_invite(short, key)
                                code = owner.peer_invite(owner.library.key)
                                args.transfers = Transfers(status, port, owner.library, invite=code)
                                marker(status, {"port": port, "ticket": full_ticket})
                                announced = True
                    elif local_ready(port):
                        data = {"port": port, "listener": secrets.token_hex(16)}
                        if guest:
                            data.update(room=PEER_ROOM, guest=guest)
                        args.transfers = Transfers(status, port, token=guest)
                        marker(status, data)
                        announced = True
                    if not announced and time.monotonic() >= initial_deadline:
                        raise TimeoutError("Iroh did not start")
                if args.transfers:
                    args.transfers.route = getattr(tickets, "route", None)
                    if not owner and args.transfers.restart_transport():
                        break
                cancelled.wait(.15)
            if (stopping() and owner and args.transfers and args.transfers.standalone
                    and owner.library.end_share() and proc.poll() is None):
                # The next authenticated heartbeat receives 410. Never wait on
                # receiver acknowledgements or keep serving media after Stop.
                time.sleep(2.5)
        if not announced and time.monotonic() >= initial_deadline:
            raise TimeoutError("Iroh did not start")
        if not stopping():
            cancelled.wait(.75)


def cd_track_extent(toc, track):
    """Standard READ_TOC entries use minute/second/frame with a 150-frame lead-in."""
    if len(toc) < 4 or not 1 <= toc[2] <= track <= toc[3] <= 99:
        raise ValueError("track not present")
    entry = 4 + 8*(track-toc[2])
    if len(toc) < entry+16 or toc[entry+2] != track or toc[entry+1] & 4:
        raise ValueError("not an audio track")
    if toc[entry+10] != (track+1 if track < toc[3] else 0xaa):
        raise ValueError("invalid next track")
    def position(at):
        minute, second, frame = toc[at+5:at+8]
        if minute >= 100 or second >= 60 or frame >= 75:
            raise ValueError("invalid position")
        return (minute*60+second)*75+frame-150
    first, end = position(entry), position(entry+8)
    if first < 0 or first >= end:
        raise ValueError("invalid track")
    return first, end-first


def write_cd_wave(target, first, sectors, read_audio):
    import wave
    # A full header from the first write lets mpv start before the last sector.
    with wave.open(target, "wb") as wav:
        wav.setparams((2, 2, 44100, sectors*588, "NONE", "NONE"))
        while sectors:
            count = min(16, sectors)
            for attempt in range(4):
                try:
                    data = read_audio(first, count)
                    if len(data) != count*2352:
                        raise OSError("short audio sector")
                    break
                except OSError:
                    if attempt == 3:
                        raise
                    count = max(1, count//2)
            wav.writeframesraw(data)
            first += count
            sectors -= count


def cd_text(raw):
    """Decode title and performer packs from the primary CD-TEXT language."""
    size = int.from_bytes(raw[:2], "big")+2
    if size < 22 or size > len(raw) or (size-4) % 18:
        return {}
    packs = [raw[i:i+18] for i in range(4, size, 18) if not raw[i+3] & 0x70]
    packs.sort(key=lambda p: p[2])
    code = next((p[4] for p in packs if p[0] == 0x8f and p[1] == 0), 0)
    encoding = {0: "latin-1", 1: "ascii", 0x80: "cp932"}.get(code)
    if not encoding:
        return {}
    tags = {}
    for kind, field in ((0x80, "titles"), (0x81, "artists")):
        parts = [p for p in packs if p[0] == kind and not p[1] & 0x80]
        if not parts or parts[0][1] > 1:
            continue
        data = b"".join(p[4:16] for p in parts)
        if parts[0][3] & 0x80:
            data = data.replace(b"\0\0", b"\0")
        values = [""]*parts[0][1]
        for value in data.rstrip(b"\0").split(b"\0")[:100]:
            if value == b"\t" and values:
                values.append(values[-1])
            else:
                values.append(" ".join(value.decode(encoding, "replace").split())[:512])
        if any(values):
            tags[field] = values
    return tags


def cd_info(drive, toc):
    if not re.fullmatch(r"01[0-9A-F]{802}", toc):
        raise ValueError("invalid disc table")
    digest = hashlib.sha1(toc.encode("ascii"), usedforsecurity=False).digest()
    info = {"id": base64.b64encode(digest).decode("ascii").translate(str.maketrans("+/=", "._-"))}
    try:
        with cd_device(drive) as ioctl:
            # IOCTL_CDROM_READ_TOC_EX, CDROM_READ_TOC_EX_FORMAT_CDTEXT.
            info.update(cd_text(ioctl(0x24054, bytes([5, 0, 0, 0]), 65535)))
    except (OSError, ValueError):
        # Many drives lack CD-TEXT. Online identification still works.
        pass
    return info


@contextmanager
def cd_device(drive):
    from ctypes import wintypes as wt
    if not WIN or not re.fullmatch("[A-Z]:", drive):
        raise ValueError("invalid drive")
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.GetDriveTypeW.argtypes = [wt.LPCWSTR]
    if kernel.GetDriveTypeW(drive + "\\") != 5:
        raise ValueError("not an optical drive")
    kernel.CreateFileW.restype = wt.HANDLE
    kernel.CreateFileW.argtypes = [wt.LPCWSTR, wt.DWORD, wt.DWORD, wt.LPVOID,
                                   wt.DWORD, wt.DWORD, wt.HANDLE]
    kernel.DeviceIoControl.argtypes = [wt.HANDLE, wt.DWORD, wt.LPVOID, wt.DWORD,
                                      wt.LPVOID, wt.DWORD, ctypes.POINTER(wt.DWORD), wt.LPVOID]
    kernel.CloseHandle.argtypes = [wt.HANDLE]
    handle = kernel.CreateFileW("\\\\.\\"+drive, 0x80000000, 3, None, 3, 0, None)
    if handle == wt.HANDLE(-1).value:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        def ioctl(code, request, capacity):
            result = ctypes.create_string_buffer(capacity)
            used = wt.DWORD()
            if not kernel.DeviceIoControl(handle, code, request, len(request or b""),
                                          result, capacity, ctypes.byref(used), None):
                raise ctypes.WinError(ctypes.get_last_error())
            return result.raw[:used.value]
        yield ioctl
    finally:
        kernel.CloseHandle(handle)


def read_audio_cd(drive, track, length, output, alive):
    import struct
    if (not re.fullmatch(r"kairo-cd-\d+-\d+-\d+\.wav", output.name)
            or output.parent.resolve() != Path(os.environ["TEMP"]).resolve()):
        raise ValueError("invalid disc request")
    with cd_device(drive) as ioctl:
        # IOCTL_CDROM_READ_TOC, IOCTL_CDROM_RAW_READ (ntddcdrm.h).
        first, count = cd_track_extent(ioctl(0x24000, None, 804), track)
        if abs(length-count) > 2:
            raise ValueError("disc changed")
        def read_audio(sector, n):
            if not alive():
                raise InterruptedError("CD reader cancelled")
            # RAW_READ_INFO addresses 2048-byte logical blocks, returning
            # 2352 bytes of stereo PCM per sector for TRACK_MODE_TYPE.CDDA.
            return ioctl(0x2403e, struct.pack("<qII", sector*2048, n, 2), n*2352)
        if not alive():
            return
        out = output.open("xb", buffering=0)
        try:
            with out:
                write_cd_wave(out, first, count, read_audio)
        finally:
            if not alive():
                output.unlink(missing_ok=True)


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "--cd-info":
        print(json.dumps(cd_info(sys.argv[2], sys.argv[3]), ensure_ascii=True))
        return
    if len(sys.argv) == 6 and sys.argv[1] == "--read-audio-cd":
        try:
            # mpv aborts the PyInstaller launcher on unload. Its worker
            # must release the drive immediately too, even on track skips.
            with owner_watch(os.getppid()) as alive:
                read_audio_cd(sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), Path(sys.argv[5]), alive)
        except (OSError, ValueError, KeyError) as exc:
            # Report a numeric drive error only. No paths, track names or user info.
            print("CD_ERROR=" + str(getattr(exc, "winerror", None) or 0), file=sys.stderr)
            raise SystemExit(1)
        return
    if len(sys.argv) == 3 and sys.argv[1] == "--share-preview":
        if __package__:
            from .kairo_transfers import preview_selection
        else:
            from kairo_transfers import preview_selection
        try:
            with open(sys.argv[2], "rb") as file:
                response = {"files": preview_selection(json.load(file))}
        except (OSError, ValueError, KeyError, TypeError) as problem:
            response = {"error": "Too many files" if str(problem) == "Too many files" else "Check selected files or folder"}
        sys.stdout.buffer.write(json.dumps(response).encode("ascii"))
        return
    if sys.argv[1:] == ["--media-request"]:
        if __package__:
            from .kairo_media_servers import handle_request
        else:
            from kairo_media_servers import handle_request
        try:
            payload = os.environ.pop("KAIRO_MEDIA_REQUEST", None)
            if payload is None:
                payload = sys.stdin.buffer.read(24577).decode("utf-8")
            if len(payload.encode("utf-8")) > 24576:
                raise ValueError("Request is too large")
            request = json.loads(payload)
            if not isinstance(request, dict):
                raise ValueError("Invalid request")
            if request.get("action") in {"proxy", "proxy-session", "proxy-register", "inspect-media"}:
                if __package__:
                    from .kairo_media_proxy import inspect_media, register_proxy, serve_proxy
                else:
                    from kairo_media_proxy import inspect_media, register_proxy, serve_proxy
                if request["action"] in {"proxy", "proxy-session"}:
                    response = serve_proxy(request, owner_watch)
                else:
                    response = register_proxy(request) if request["action"] == "proxy-register" else inspect_media(request)
            else:
                response = handle_request(request)
        except Exception:
            response = {"ok": False, "error": "Could not process the media server request."}
        sys.stdout.buffer.write((json.dumps(response, ensure_ascii=False) + "\n").encode("utf-8"))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("role", choices=("host", "guest"))
    parser.add_argument("--status", type=Path, required=True)
    parser.add_argument("--owner", type=int, required=True)
    parser.add_argument("--ticket")
    args = parser.parse_args()
    if args.owner <= 0 or (args.role == "guest" and not (
            TICKET.fullmatch(args.ticket or "") or expand_invite(args.ticket or ""))):
        parser.error("Invalid player or ticket")
    if args.role == "host" and args.ticket:
        parser.error("Hosting generates its own ticket")
    if not binary_path().is_file():
        parser.error("The Iroh transport is missing")
    cancelled = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: cancelled.set())
    signal.signal(signal.SIGINT, lambda *_: cancelled.set())
    stop_file = args.status.with_suffix(".stop")
    try:
        with owner_watch(args.owner) as alive:
            supervise(args, cancelled, args.status, stop_file, alive)
    finally:
        for file in (args.status, stop_file, args.status.with_suffix(".tmp")):
            file.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
