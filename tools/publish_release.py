#!/usr/bin/env python3
"""Stage, verify, and publish the reviewed release from a GitHub Actions runner.

Public releases and conflicting tags are never overwritten. A complete draft
from the same source can be reused; its original installers remain unchanged.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import Request, urlopen

from stage_release import ROOT, digest, download, parse_manifest, release_assets


REPOSITORY = "dnuow/kairo"
WORKFLOW = "installer-smoke.yml"


def api(path: str, *, method: str = "GET", data: dict | None = None, missing: bool = False):
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "KAIRO-release-publisher",
               "Authorization": "Bearer " + os.environ["GH_TOKEN"], "X-GitHub-Api-Version": "2022-11-28"}
    body = None
    if data is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(data).encode("utf-8")
    request = Request(f"https://api.github.com/repos/{REPOSITORY}/{path}", data=body,
                      headers=headers, method=method)
    try:
        with urlopen(request, timeout=60) as response:
            raw = response.read()
            return json.loads(raw) if raw else None
    except HTTPError as error:
        if missing and error.code == 404:
            return None
        # Error bodies may contain account or authentication details; report the
        # endpoint and status without printing request headers or credentials.
        raise RuntimeError(f"GitHub {method} {path} returned HTTP {error.code}") from None


def gh(*arguments: str) -> None:
    subprocess.run(["gh", *arguments, "--repo", REPOSITORY], check=True, timeout=1200)


def identity() -> tuple[str, str, str]:
    if os.environ.get("GITHUB_REPOSITORY") != REPOSITORY or os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("Publishing is restricted to this repository's GitHub Actions runner")
    version = (ROOT / "VERSION").read_text(encoding="ascii").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Invalid VERSION")
    source = os.environ["GITHUB_SHA"]
    if not re.fullmatch(r"[0-9a-f]{40}", source):
        raise ValueError("Invalid source commit")
    branch = os.environ["GITHUB_REF_NAME"]
    if branch != f"release/{version}":
        raise RuntimeError("Release must run from its matching release branch")
    reference = api("git/ref/heads/" + quote(branch, safe=""))
    if reference["object"]["sha"] != source:
        raise RuntimeError("The release branch advanced; this build has been superseded")
    local = subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True).strip()
    if local != source:
        raise RuntimeError("Checked-out source differs from the workflow commit")
    return version, source, branch


def marker(source: str) -> str:
    return f"<!-- kairo-release-source:{source} -->"


def release_notes(version: str, source: str) -> str:
    return f"""## Media servers and web Watch Together

- Open **Online Media → Media servers** to connect Subsonic/OpenSubsonic, Jellyfin, Emby, WebDAV, UPnP/DLNA, and HTTP or playlist sources. Compatible servers include Navidrome and foobar2000's UPnP media-server component.
- Browse, search where supported, play at original quality, and add server items to the regular queue, playlists, favorites, and bookmarks. Saved references keep passwords and temporary stream tokens out of those collections.
- Reach servers through LAN addresses, reverse-proxy prefixes, or HTTP/HTTPS tunnels. Custom request headers and a UPnP media URL override are available for remote access. LAN discovery is optional.
- Server requests use the existing packaged helper on demand. Catalog results are bounded; authenticated playback uses a temporary streaming proxy that stops with the item. There is no whole-library synchronization or idle service.

- Share a local video or supported web video already playing in the host's mpv session. Source resolution and request headers stay on the host; guests receive the room's shared stream.
- **Watch Together** has its own **Start watching** / **Join room** lobby and video controls. Guests can open **Online media → Watch Together → Join room** with no video loaded. Music **Jams** keeps **Start Jam** / **Join Jam** and its shared queue.
- Turn on **Guest controls** to let Watch Together guests pause, resume, and seek supported videos. Live rooms disable seeking, and resuming returns everyone to the live edge.
- Guests watch in a dedicated video window at up to 1080p with the source frame rate preserved, including 60 fps and higher, without upscaling or frame duplication. H.264 quality encoding uses CRF 18 with a 48 Mbps video bitrate ceiling and AAC audio at 192 kbps. Real-time sharing depends on the host's encoding capacity and upload bandwidth. Protected content and websites that mpv cannot play are outside the supported sources.
- Watch Together synchronizes play/pause, position, speed, audio selection, and primary/secondary text subtitles. Each subtitle track has independent delay, visibility, and position. Guest controls can update the room from either the room controls or the guest video window. Volume and fullscreen remain local. Text subtitles are shared as plain text; ASS styling and bitmap subtitles are not reproduced.

Update both players to {version}. Windows **Full** includes the player and streaming tools; Lite and UI-only use their documented external dependencies. Linux users should install the dependencies described by `install.sh`.

Existing installations can use **Settings → System → Sync from GitHub**, or run the platform installer. Existing preferences, Library, playlists, history, bookmarks, and configuration are preserved by the update paths. Keep **Keep existing mpv.conf and input.conf** selected in Windows setup.

The release gates cover Windows and Linux playback/reconnection, packaged helpers, fresh installs, reinstalls, and upgrading from 0.6.13. A separate two-home-network CGNAT session remains a real-world check; no large-room capacity claim is made.

All six downloads are listed in **SHA256SUMS.txt**. Source: [{source[:12]}](https://github.com/{REPOSITORY}/commit/{source}).

{marker(source)}
"""


def remote_manifest(tag: str) -> bytes:
    with tempfile.TemporaryDirectory(prefix="kairo-release-manifest-") as temporary:
        gh("release", "download", tag, "--pattern", "SHA256SUMS.txt", "--dir", temporary)
        return (Path(temporary) / "SHA256SUMS.txt").read_bytes()


def verify_asset_metadata(release: dict, manifest: bytes, checksum: str) -> None:
    expected = parse_manifest(manifest)
    expected["SHA256SUMS.txt"] = checksum
    for asset in release["assets"]:
        name = asset["name"]
        if asset.get("state") != "uploaded" or asset.get("size", 0) <= 0:
            raise RuntimeError(f"Release asset is not fully uploaded: {name}")
        if asset.get("digest"):
            if asset["digest"] != "sha256:" + expected[name]:
                raise RuntimeError(f"Release asset changed after testing: {name}")
        else:
            with tempfile.TemporaryDirectory(prefix="kairo-release-check-") as temporary:
                gh("release", "download", release["tag_name"], "--pattern", name, "--dir", temporary)
                if digest(Path(temporary) / name) != expected[name]:
                    raise RuntimeError(f"Release asset changed after testing: {name}")


def validate_tag(tag: str, source: str, *, create: bool = False) -> None:
    path = "git/ref/tags/" + quote(tag, safe="")
    existing = api(path, missing=True)
    if existing is None and create:
        api("git/refs", method="POST", data={"ref": "refs/tags/" + tag, "sha": source})
        existing = api(path)
    if existing is None or existing["object"]["type"] != "commit" or existing["object"]["sha"] != source:
        raise RuntimeError("The release tag is missing or points to another commit; no tag was replaced")


def stage(args: argparse.Namespace) -> None:
    version, source, branch = identity()
    tag = "v" + version
    required = release_assets(version)
    local_manifest = args.assets / "SHA256SUMS.txt"
    local = parse_manifest(local_manifest.read_bytes())
    if set(local) != set(required):
        raise ValueError("The release manifest must describe exactly six deliverables")
    for name, expected in local.items():
        if digest(args.assets / name) != expected:
            raise ValueError(f"Local release asset does not match its manifest: {name}")
    release = api("releases/tags/" + tag, missing=True)
    if release is not None:
        if not release["draft"] or marker(source) not in (release.get("body") or ""):
            raise RuntimeError("A public or unrelated release already exists; it was left unchanged")
    validate_tag(tag, source, create=True)
    if release is None:
        release = api("releases", method="POST", data={
            "tag_name": tag, "target_commitish": source, "name": f"KAIRO {version}",
            "body": release_notes(version, source), "draft": True, "prerelease": False,
        })
    assets = {asset["name"]: asset for asset in release["assets"]}
    if set(assets) - set(required) - {"SHA256SUMS.txt"}:
        raise RuntimeError("The draft contains unexpected assets; no files were replaced")
    reused = "SHA256SUMS.txt" in assets
    if reused:
        if set(assets) != set(required) | {"SHA256SUMS.txt"}:
            raise RuntimeError("The existing draft manifest describes an incomplete upload")
        old_bytes = remote_manifest(tag)
        old = parse_manifest(old_bytes)
        if set(old) != set(required):
            raise RuntimeError("Existing draft has an unexpected manifest")
        # Inno Setup embeds build timestamps. Reuse an already staged set of
        # installers if its reproducible source and application patch agree.
        for name in (f"KAIRO-{version}-GitHub-Update.zip", "KAIRO-Patch.tar.gz"):
            if old[name] != local[name]:
                raise RuntimeError("Existing draft was built from different source; no files were replaced")
        local_manifest.write_bytes(old_bytes)
    else:
        # Resume only byte-identical partial uploads. A differing partial draft
        # requires deliberate cleanup; never clobber an asset silently.
        for name, asset in assets.items():
            expected = "sha256:" + local[name]
            if asset.get("digest") != expected:
                with tempfile.TemporaryDirectory(prefix="kairo-release-resume-") as temporary:
                    gh("release", "download", tag, "--pattern", name, "--dir", temporary)
                    if digest(Path(temporary) / name) != local[name]:
                        raise RuntimeError(f"Conflicting partial draft asset: {name}")
        for name in required:
            if name not in assets:
                gh("release", "upload", tag, str(args.assets / name))
        # The checksum file is uploaded last, marking the asset set complete.
        gh("release", "upload", tag, str(local_manifest))
    release = api("releases/" + str(release["id"]))
    if set(a["name"] for a in release["assets"]) != set(required) | {"SHA256SUMS.txt"}:
        raise RuntimeError("The staged release asset inventory is incomplete")
    state = {"version": version, "source": source, "branch": branch, "tag": tag,
             "release_id": release["id"], "checksums": digest(local_manifest), "reused_draft": reused}
    args.state.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
    print(f"Draft {tag} is staged at source {source}; manifest {state['checksums']}")


def load_state(file: Path) -> dict:
    state = json.loads(file.read_text(encoding="utf-8"))
    version, source, branch = identity()
    if (state["version"], state["source"], state["branch"]) != (version, source, branch):
        raise RuntimeError("Release state does not match this workflow")
    validate_tag(state["tag"], source)
    return state


def smoke(args: argparse.Namespace) -> None:
    state = load_state(args.state)
    endpoint = f"actions/workflows/{WORKFLOW}/runs?event=workflow_dispatch&per_page=100"
    before = {run["id"] for run in api(endpoint)["workflow_runs"]}
    api(f"actions/workflows/{WORKFLOW}/dispatches", method="POST",
        data={"ref": state["branch"], "inputs": {"checksums": state["checksums"]}})
    deadline = time.monotonic() + 30 * 60
    selected = None
    while time.monotonic() < deadline:
        if selected is None:
            candidates = [run for run in api(endpoint)["workflow_runs"]
                          if run["id"] not in before and run["head_sha"] == state["source"]
                          and run["head_branch"] == state["branch"]]
            if len(candidates) > 1:
                raise RuntimeError("Multiple matching installer checks appeared; refusing ambiguous approval")
            if candidates:
                selected = candidates[0]["id"]
                print(f"Waiting for installer checks: https://github.com/{REPOSITORY}/actions/runs/{selected}", flush=True)
        if selected is not None:
            run = api(f"actions/runs/{selected}")
            if run["status"] == "completed":
                if run["conclusion"] != "success":
                    raise RuntimeError(f"Installer checks concluded {run['conclusion']}; release remains a draft")
                state["smoke_run"] = selected
                args.state.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
                return
        time.sleep(10)
    raise TimeoutError("Installer checks did not complete in time; release remains a draft")


def publish(args: argparse.Namespace) -> None:
    state = load_state(args.state)
    run = api(f"actions/runs/{state['smoke_run']}")
    if (run["head_sha"] != state["source"] or run["head_branch"] != state["branch"]
            or run["event"] != "workflow_dispatch" or run["status"] != "completed"
            or run["conclusion"] != "success" or run["path"] != ".github/workflows/" + WORKFLOW):
        raise RuntimeError("Installer approval is missing or does not match the candidate")
    release = api(f"releases/{state['release_id']}")
    if (not release["draft"] or marker(state["source"]) not in (release.get("body") or "")
            or release["tag_name"] != state["tag"]):
        raise RuntimeError("The staged release changed; no public release was modified")
    if set(a["name"] for a in release["assets"]) != set(release_assets(state["version"])) | {"SHA256SUMS.txt"}:
        raise RuntimeError("Staged asset inventory changed after testing")
    import hashlib
    manifest = remote_manifest(state["tag"])
    if hashlib.sha256(manifest).hexdigest() != state["checksums"]:
        raise RuntimeError("The staged checksum manifest changed after testing")
    verify_asset_metadata(release, manifest, state["checksums"])
    result = api(f"releases/{state['release_id']}", method="PATCH",
                 data={"draft": False, "prerelease": False, "make_latest": "true"})
    if result["draft"]:
        raise RuntimeError("GitHub did not confirm publication")
    print(f"Published {result['html_url']} at {state['source']}")


def verify_public(args: argparse.Namespace) -> None:
    state = load_state(args.state)
    destination = args.output
    base = f"https://github.com/{REPOSITORY}/releases/download/{state['tag']}/"
    manifest = destination / "SHA256SUMS.txt"
    download(base + manifest.name, manifest, state["checksums"])
    entries = parse_manifest(manifest.read_bytes())
    if set(entries) != set(release_assets(state["version"])):
        raise RuntimeError("Public release inventory differs from the tested draft")
    with ThreadPoolExecutor(max_workers=3) as pool:
        futures = [pool.submit(download, base + name, destination / name, expected)
                   for name, expected in entries.items()]
        for future in futures:
            future.result()
    latest = api("releases/latest")
    if latest["tag_name"] != state["tag"] or latest["draft"]:
        raise RuntimeError("The public latest release does not select this update")
    print("All six public downloads match the staged checksums")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("stage", "smoke", "publish", "verify-public"))
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--assets", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.command == "stage":
        if args.assets is None:
            parser.error("stage requires --assets")
        stage(args)
    elif args.command == "smoke":
        smoke(args)
    elif args.command == "publish":
        publish(args)
    else:
        if args.output is None:
            parser.error("verify-public requires --output")
        verify_public(args)


if __name__ == "__main__":
    main()
