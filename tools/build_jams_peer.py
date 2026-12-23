#!/usr/bin/env python3
"""Bundle the Jam peer and pinned Iroh transport for the current platform."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
from urllib.parse import urlsplit
from urllib.request import Request, urlopen
import zipfile

ROOT = Path(__file__).resolve().parent
REPO = "https://github.com/n0-computer/dumbpipe"
TAG = "v0.40.3"
RELEASE = f"{REPO}/releases/download/{TAG}"
ASSETS = {
    "Windows": ("windows-x86_64.zip", "9dfb34cd7f5a453e6e13c33b03965de47eaaf31329347010dea8b14db0b02627"),
    "Linux": ("linux-x86_64.tar.gz", "c6677ab6fc621daa2e6f72a5c35673719455673a06e2c9fe6501c66dfdb5d445"),
}


def fetch(url, output):
    with urlopen(url, timeout=30) as source, output.open("wb") as target:
        shutil.copyfileobj(source, target)


def extract_binary(archive, path):
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive) as bundle:
            member, = [name for name in bundle.namelist() if Path(name).name == path.name]
            path.write_bytes(bundle.read(member))
    else:
        with tarfile.open(archive) as bundle:
            member, = [file for file in bundle if file.isfile() and Path(file.name).name == path.name]
            with bundle.extractfile(member) as stream:
                path.write_bytes(stream.read())
    path.chmod(0o755)


def check_media_proxy(exe):
    media = b"packaged-media-proxy-fixture" * 64
    header = {"X-Media-Fixture": "private-build-fixture"}

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.headers.get("X-Media-Fixture") != header["X-Media-Fixture"]:
                self.send_error(401)
                return
            if self.path == "/live.m3u8":
                body = b"#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\nclip.mp3\n"
                self.send_response(200)
                self.send_header("Content-Type", "application/vnd.apple.mpegurl")
            elif self.path == "/clip.mp3" and self.headers.get("Range") == "bytes=4-15":
                body = media[4:16]
                self.send_response(206)
                self.send_header("Content-Range", "bytes 4-15/" + str(len(media)))
                self.send_header("Content-Type", "audio/mpeg")
            else:
                self.send_error(404)
                return
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    def request(payload):
        env = os.environ.copy()
        env.pop("KAIRO_MEDIA_REQUEST", None)
        result = subprocess.run([str(exe), "--media-request"], input=json.dumps(payload).encode(),
                                env=env, capture_output=True, check=True, timeout=15)
        response = json.loads(result.stdout)
        if response.get("ok") is not True:
            raise RuntimeError("The bundled media proxy startup check failed")
        return response

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as fixture, tempfile.TemporaryDirectory(prefix="kairo-proxy-check-") as config:
        fixture.daemon_threads = True
        thread = threading.Thread(target=fixture.serve_forever, kwargs={"poll_interval": .05}, daemon=True)
        thread.start()
        try:
            base = "http://127.0.0.1:" + str(fixture.server_port)
            source = request({"action": "save", "config_dir": config,
                              "source": {"name": "Build fixture", "type": "http", "url": base + "/clip.mp3", "headers": header}})["source"]
            item = request({"action": "browse", "config_dir": config, "source_id": source["id"]})["items"][0]
            inspected = request({"action": "inspect-media", "url": base + "/live.m3u8", "headers": header})
            if inspected != {"ok": True, "is_hls": True, "is_live": True}:
                raise RuntimeError("The bundled media inspector misclassified live HLS")
            for cancel_launcher in (False, True):
                state = Path(config) / "cache" / "media-proxy-check.json"
                payload = {"action": "proxy", "config_dir": config, "source_id": source["id"],
                           "item_id": item["id"], "state_path": str(state), "owner": os.getpid()}
                env = dict(os.environ, KAIRO_MEDIA_REQUEST=json.dumps(payload))
                process = subprocess.Popen([str(exe), "--media-request"], env=env, stdin=subprocess.DEVNULL,
                                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                try:
                    deadline = time.monotonic() + 15
                    while not state.exists() and process.poll() is None and time.monotonic() < deadline:
                        time.sleep(.02)
                    if not state.exists():
                        raise RuntimeError("The bundled media proxy did not publish readiness")
                    ready = json.loads(state.read_text(encoding="utf-8"))
                    address = urlsplit(ready.get("url", ""))
                    if ready.get("ok") is not True or ready.get("headers") != {} or address.hostname != "127.0.0.1":
                        raise RuntimeError("The bundled media proxy returned invalid readiness")
                    with urlopen(Request(ready["url"], headers={"Range": "bytes=4-15"}), timeout=5) as response:
                        if response.status != 206 or response.read(1024) != media[4:16]:
                            raise RuntimeError("The bundled media proxy did not preserve authenticated seeking")
                    state.unlink()
                    if cancel_launcher:
                        process.kill()
                    deadline = time.monotonic() + 1
                    while True:
                        try:
                            with socket.create_connection((address.hostname, address.port), timeout=.1):
                                pass
                        except OSError:
                            break
                        if time.monotonic() >= deadline:
                            raise RuntimeError("The bundled media proxy remained active after playback ended")
                        time.sleep(.01)
                    stdout, stderr = process.communicate(timeout=5)
                    if not cancel_launcher and (process.returncode or stderr or json.loads(stdout) != {"ok": True, "stopped": True}):
                        raise RuntimeError("The bundled media proxy did not shut down cleanly")
                    if state.exists() or Path(str(state) + ".tmp").exists():
                        raise RuntimeError("The bundled media proxy left temporary playback state")
                finally:
                    state.unlink(missing_ok=True)
                    if process.poll() is None:
                        process.kill()
                    try:
                        process.communicate(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.wait(timeout=5)
                        process.stdout.close()
                        process.stderr.close()
        finally:
            fixture.shutdown()
            thread.join(timeout=2)


def sign_windows(file):
    """Opt-in Authenticode for a provisioned Windows build machine."""
    thumbprint = os.environ.get("KAIRO_SIGN_THUMBPRINT", "").strip().upper()
    if not thumbprint:
        print("No KAIRO_SIGN_THUMBPRINT configured. Building unsigned.", flush=True)
        return
    if not re.fullmatch("[0-9A-F]{40}", thumbprint):
        raise ValueError("Expected a Windows code signing certificate thumbprint")
    if platform.system() != "Windows":
        raise RuntimeError("Windows certificate store required")
    timestamp = os.environ.get("KAIRO_TIMESTAMP_URL", "")
    if urlsplit(timestamp).scheme != "https" or not urlsplit(timestamp).hostname:
        raise ValueError("Set KAIRO_TIMESTAMP_URL to an HTTPS RFC 3161 timestamp service")
    sdk = Path(os.environ["ProgramFiles(x86)"])/"Windows Kits"/"10"/"bin"
    tools = sorted(sdk.glob("*/x64/signtool.exe"))
    if not tools:
        raise RuntimeError("Windows SDK SignTool missing")
    # /sha1 identifies the certificate. Both the file and timestamp use SHA-256.
    subprocess.run([str(tools[-1]), "sign", "/sha1", thumbprint, "/fd", "SHA256",
                    "/tr", timestamp, "/td", "SHA256", str(file)], check=True, timeout=180)
    subprocess.run([str(tools[-1]), "verify", "/pa", "/all", "/tw", str(file)],
                   check=True, timeout=90)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--archive", type=Path, help="Use a previously downloaded official release archive")
    args = parser.parse_args()
    system = platform.system()
    if system not in ASSETS or platform.machine().lower() not in ("amd64", "x86_64"):
        parser.error("This build supports Windows and Linux x86-64")
    filename, digest = ASSETS[system]
    out = args.output.resolve()
    scratch = out / "build"
    scratch.mkdir(parents=True, exist_ok=True)
    name = f"dumbpipe-{TAG}-{filename}"
    archive = args.archive or scratch / name
    if not archive.exists() and not args.archive:
        fetch(f"{RELEASE}/{name}", archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
        raise RuntimeError("The Iroh transport archive did not match its pinned SHA-256")
    tool = scratch / ("dumbpipe.exe" if system == "Windows" else "dumbpipe")
    extract_binary(archive, tool)
    notices = out / "jams-licenses"
    notices.mkdir(exist_ok=True)
    for label in ("LICENSE-APACHE", "LICENSE-MIT"):
        fetch(f"https://raw.githubusercontent.com/n0-computer/dumbpipe/{TAG}/{label}",
              notices / f"dumbpipe-{label}.txt")
    (notices / "SOURCE.txt").write_text(f"Dumbpipe {TAG}\n{REPO}/tree/{TAG}\n", encoding="utf-8")
    metadata = []
    if system == "Windows":
        import importlib.metadata
        trust = importlib.metadata.distribution("truststore")
        license_file = next(p for p in trust.files if str(p).endswith(".dist-info/licenses/LICENSE"))
        shutil.copyfile(trust.locate_file(license_file), notices / "truststore-LICENSE.txt")
        version = (ROOT.parent / "VERSION").read_text().strip()
        major, minor, patch = map(int, version.split("."))
        values = (major, minor, patch, 0)
        fields = {
            "CompanyName": "KAIRO", "ProductName": "KAIRO Media Player",
            "FileDescription": "KAIRO Media Sharing and Jams",
            "OriginalFilename": "kairo-jams-peer.exe", "InternalName": "kairo-jams-peer",
            "FileVersion": version, "ProductVersion": version,
        }
        strings = ", ".join(f"StringStruct({k!r}, {v!r})" for k, v in fields.items())
        resource = scratch / "version.txt"
        resource.write_text(
            f"VSVersionInfo(ffi=FixedFileInfo(filevers={values}, prodvers={values}, "
            "mask=63, flags=0, OS=262148, fileType=1, subtype=0, date=(0,0)), "
            f"kids=[StringFileInfo([StringTable('040904B0', [{strings}])]), "
            "VarFileInfo([VarStruct('Translation', [1033, 1200])])])", encoding="utf-8")
        metadata = ["--version-file", str(resource)]
    subprocess.run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onefile", "--noupx", *metadata,
                    "--name", "kairo-jams-peer", "--distpath", str(out), "--workpath", str(scratch / "work"),
                    "--specpath", str(scratch), "--add-binary", f"{tool}:.",
                    str(ROOT / "kairo_jams_peer.py")], check=True)
    exe = out / ("kairo-jams-peer.exe" if system == "Windows" else "kairo-jams-peer")
    if system == "Windows":
        sign_windows(exe)
    subprocess.run([str(exe), "--help"], check=True)
    with tempfile.TemporaryDirectory(prefix="kairo-media-check-") as config:
        request = json.dumps({"action": "list", "config_dir": config})
        env = os.environ.copy()
        env.pop("KAIRO_MEDIA_REQUEST", None)
        for use_env in (False, True):
            if use_env:
                env["KAIRO_MEDIA_REQUEST"] = request
            result = subprocess.run([str(exe), "--media-request"], env=env,
                                    input=None if use_env else request.encode("utf-8"),
                                    capture_output=True, check=True, timeout=30)
            data = json.loads(result.stdout)
            if data.get("ok") is not True or data.get("sources") != []:
                raise RuntimeError("The bundled media server client did not pass its startup check")
    check_media_proxy(exe)


if __name__ == "__main__":
    main()
