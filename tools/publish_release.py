#!/usr/bin/env python3
"""Stage, verify, and publish the reviewed release from a GitHub Actions runner.

A refresh stages a separate draft and archives the exact original release before
moving its version tag. A complete draft from the same source can be reused.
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
DEFAULT_BRANCH = "main"


def api(path: str, *, method: str = "GET", data: dict | None = None, missing: bool = False):
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "KAIRO-release-publisher",
               "Authorization": "Bearer " + os.environ["GH_TOKEN"], "X-GitHub-Api-Version": "2022-11-28"}
    body = None
    if data is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(data).encode("utf-8")
    endpoint = f"https://api.github.com/repos/{REPOSITORY}" + ("/" + path if path else "")
    request = Request(endpoint, data=body,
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


def default_branch_head() -> str:
    repository = api("")
    if repository.get("default_branch") != DEFAULT_BRANCH:
        raise RuntimeError("The repository default branch changed; release promotion needs review")
    return api("git/ref/heads/" + quote(DEFAULT_BRANCH, safe=""))["object"]["sha"]


def require_default_source(source: str) -> None:
    if default_branch_head() != source:
        raise RuntimeError("The verified release source must be the default branch head before publication")


def wait_for_default_source(timeout: float = 900) -> None:
    deadline = time.monotonic() + timeout
    announced = False
    while True:
        _, source, _ = identity()
        if default_branch_head() == source:
            print(f"Verified release source is on {DEFAULT_BRANCH}: {source}", flush=True)
            return
        if not announced:
            print(f"Waiting for the verified source {source} to be promoted to {DEFAULT_BRANCH}", flush=True)
            announced = True
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("The verified release source was not promoted to the default branch in time")
        time.sleep(min(10, remaining))


def release_for_tag(tag: str) -> dict | None:
    # The tag endpoint describes published releases. Authorized collection
    # reads also include drafts, which must be found before resuming an upload.
    matches = {}
    for page in range(1, 21):
        releases = api(f"releases?per_page=100&page={page}")
        if not isinstance(releases, list):
            raise RuntimeError("Unexpected release inventory")
        for release in releases:
            if release.get("tag_name") == tag:
                matches[release["id"]] = release
        if len(matches) > 1:
            raise RuntimeError("Multiple releases use the requested tag; no release was changed")
        if len(releases) < 100:
            if not matches:
                return None
            release = api("releases/" + str(next(iter(matches))))
            if release.get("tag_name") != tag:
                raise RuntimeError("The release changed during draft discovery")
            return release
    raise RuntimeError("Release inventory exceeded its safe pagination limit")


def release_notes(version: str, source: str) -> str:
    return f"""## What's new in this 0.6.16 refresh

- Media server songs use server covers in Now Playing, Jams and Discord, following your upload settings. Last.fm can use the server’s artist, title and duration when the stream omits them.
- Discord artwork uploads retry once after a temporary HTTP 412 response. Rejected uploads show the HTTP status code.
- KAIRO remembers volume changes made with the mouse wheel, keyboard and sliders. SoundCloud playlist tracks can load covers without a Recent streams entry.
- Online Media and the Activity log now distinguish regional restrictions, sign-in requests, DRM and common network failures when the player reports the cause.
- Music Jam guests can use Discord Rich Presence and Last.fm with their own settings. Scrobbling counts listening time and excludes pauses and buffering.
- Playing a guest selection puts it immediately after the previous song and keeps upcoming tracks in order. **Add to queue** still appends.
- Jam guests can use **Get this album** to search Soulseek without leaving playback. **Find track** appears when the album tag is missing.
- Both guest Add track buttons open the Music section of the Library. Guests can see their playback codec, sample rate and bitrate when available. Discord uses the shared cover when music cover uploads are enabled and retries temporary network errors.
- Windows retries a temporary file lock during Jam startup. Jams and Watch Together give clearer feedback when a helper is missing, blocked or slow to start.
- Choose Aubergine, Midnight Gold, Petrol or Ochre under **Settings > Appearance > Color theme**.

## Watch Together in the player

- Local video keeps a larger buffer for playback interruptions. A failed web video retries with a compatible format. Guests can retry the link in Room, or the host can select **Stream video** for the current video.
- Guests watch in the main KAIRO window with the source timeline, fullscreen, and read-only audio and subtitle selections. **Room** opens invitations, connection status, and sharing quality.
- The host controls play/pause, source position, speed, previous/next, audio selection, and both subtitle tracks. Volume, mute, fullscreen, output device, and video processing stay personal.
- Primary and secondary text subtitles can appear together. For local video, both players should update to keep ASS sign placement, animation and timing. The room receives the selected script’s dialogue and layout. Fonts stay local. Older clients and oversized scripts fall back to plain text. Bitmap subtitles are unsupported.
- Eligible public online videos play from the source on each PC while the room synchronizes playback. Site approval carries forward to future rooms. Local files use the shared stream.
- **Auto** starts with up to 1080p, the source frame rate, CRF 18, a 48 Mbps video ceiling, and 192 kbps AAC. It responds to repeated buffering with lower tiers and bitrate limits, then recovers gradually during stable playback. High, Balanced, Low, and Economy remain available as fixed choices.

## Music Jams

- Public online tracks from eligible music sites play from the source. Prepared copies can start streaming before the full transfer and seek in the same player. Guests can prefetch the next track.
- Music Jams use the regular Music screen with shared artwork, lyrics, and queue. Interactive guests can drag or remove played, current and upcoming tracks. Select local audio in the Library to play it for everyone, or choose **Add to queue** to keep listening during transfer. KAIRO preserves the source audio.
- Fixed a Windows issue where long metadata on a guest-added M4A could stall playback updates and cause the Jam to expire.

## Web playback and processing

- Timeline dragging shows the requested position immediately and coalesces seeks instead of repeatedly flushing web playback for every pointer move.
- Authenticated server previews reuse the active playback proxy. Protected web previews use a temporary, scoped session with the current resolved input, without saving credentials or running another site extraction for each hover.
- Video profiles reapply after file loading settles. Processing status distinguishes selected settings from shader passes that are actually executing; original-image comparison and custom shader choices remain available.

## Library and design

- UPnP discovery checks local network adapters. Add a whole server or folder to the Library, or download individual files to a configurable folder.
- Windows music scans limit FFprobe and FFmpeg reads. Partial results preserve cached tags, and rescanning retries files when the preferred reader was unavailable.
- Discord Rich Presence can reuse public album artwork from Bandcamp streams.
- Portuguese labels cover the room's playback controls, both subtitle menus, quality choices, and Library scan warnings.
- Music and Queue reuse unchanged rows while playback advances. The Library offers direct folder and server setup, and the Music screen shows Jam permissions, mute state and queue activity.
- Music Jams and Watch Together retain separate lobbies. The existing metallic controls, themes, Matrix presentation choices, Music layout, and manual queue order are preserved.

## Updating

Update both players to {version}. Windows **Full** includes the player and streaming tools; Lite and UI-only use their documented external dependencies. Linux users should install the dependencies described by `install.sh`.

Existing installations can use **Settings → System → Sync from GitHub**, or run the platform installer. Preferences, Library, playlists, history, bookmarks, and configuration are preserved by the update paths. Keep **Keep existing mpv.conf and input.conf** selected in Windows setup. Automatic installation still waits for idle playback, an empty queue, and no active room.

**Settings → System → KAIRO version** shows the version and exact source revision of this package. Each native helper is checked against its recorded source inputs before packaging.

The release gates cover Windows and Linux installers, real renderer processing, and upgrading from 0.6.15. Public relay capacity and each participant's connection still determine sustainable video quality.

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


def release_being_replaced(tag: str, revision: str, source: str) -> dict:
    if not re.fullmatch(r"[0-9a-f]{40}", revision) or revision == source:
        raise ValueError("A refresh requires the exact revision of the already published build")
    validate_tag(tag, revision)
    release = release_for_tag(tag)
    if (not release or release["draft"] or release.get("immutable") or release["prerelease"]
            or marker(revision) not in (release.get("body") or "")):
        raise RuntimeError("The expected mutable public release is unavailable")
    archive_tag = f"{tag}-original-{revision[:12]}"
    validate_tag(archive_tag, revision)
    if release_for_tag(archive_tag):
        raise RuntimeError("The archive tag already belongs to a release")
    return {"release_id": release["id"], "tag": tag, "source": revision,
            "archive_tag": archive_tag, "name": release["name"]}


def stage(args: argparse.Namespace) -> None:
    version, source, branch = identity()
    require_default_source(source)
    tag = "v" + version
    required = release_assets(version)
    local_manifest = args.assets / "SHA256SUMS.txt"
    local = parse_manifest(local_manifest.read_bytes())
    if set(local) != set(required):
        raise ValueError("The release manifest must describe exactly six deliverables")
    for name, expected in local.items():
        if digest(args.assets / name) != expected:
            raise ValueError(f"Local release asset does not match its manifest: {name}")
    previous = None
    if refresh := os.environ.get("KAIRO_REPLACE_RELEASE_SOURCE"):
        previous = release_being_replaced(tag, refresh, source)
        tag = f"{tag}-candidate-{source[:12]}"
    release = release_for_tag(tag)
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
    if previous:
        state["previous"] = previous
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
    inputs = {"checksums": state["checksums"]}
    if previous := state.get("previous"):
        inputs.update(candidate=state["tag"], installed_source=previous["source"])
    api(f"actions/workflows/{WORKFLOW}/dispatches", method="POST",
        data={"ref": state["branch"], "inputs": inputs})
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


def publish_refresh(state: dict) -> dict:
    previous = state["previous"]
    tag, original = previous["tag"], previous["source"]
    if release_being_replaced(tag, original, state["source"]) != previous:
        raise RuntimeError("The original release changed after staging")
    old_path = f"releases/{previous['release_id']}"
    new_path = f"releases/{state['release_id']}"
    ref_path = "git/refs/tags/" + quote(tag, safe="")
    try:
        # The old release keeps its ID, assets and original commit under the
        # pre-created archive tag. No release asset needs to be deleted.
        api(old_path, method="PATCH", data={
            "tag_name": previous["archive_tag"], "name": previous["name"] + " (original)",
            "prerelease": True, "make_latest": "false",
        })
        archived = api(old_path)
        if archived["tag_name"] != previous["archive_tag"] or not archived["prerelease"]:
            raise RuntimeError("GitHub did not confirm the original release archive")
        validate_tag(tag, original)
        api(ref_path, method="PATCH", data={"sha": state["source"], "force": False})
        validate_tag(tag, state["source"])
        result = api(new_path, method="PATCH", data={
            "tag_name": tag, "target_commitish": state["source"], "draft": False,
            "prerelease": False, "make_latest": "true",
        })
        if result["tag_name"] != tag or result["draft"]:
            raise RuntimeError("GitHub did not confirm the refreshed release")
        return result
    except Exception:
        # Inspect the live state first: the last request may have succeeded
        # even if its reply was lost.
        candidate = api(new_path)
        if candidate["tag_name"] == tag and not candidate["draft"]:
            validate_tag(tag, state["source"])
            return candidate
        if candidate["tag_name"] != state["tag"] or not candidate["draft"]:
            raise RuntimeError("Candidate changed during refresh; inspect both releases before retrying")
        pointed = api("git/ref/tags/" + quote(tag, safe=""))["object"]["sha"]
        if pointed == state["source"]:
            api(ref_path, method="PATCH", data={"sha": original, "force": True})
        validate_tag(tag, original)
        archived = api(old_path)
        if archived["tag_name"] == previous["archive_tag"]:
            api(old_path, method="PATCH", data={
                "tag_name": tag, "name": previous["name"], "prerelease": False, "make_latest": "true",
            })
        raise


def publish(args: argparse.Namespace) -> None:
    state = load_state(args.state)
    require_default_source(state["source"])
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
    if state.get("previous"):
        result = publish_refresh(state)
    else:
        result = api(f"releases/{state['release_id']}", method="PATCH",
                     data={"draft": False, "prerelease": False, "make_latest": "true"})
    if result["draft"]:
        raise RuntimeError("GitHub did not confirm publication")
    print(f"Published {result['html_url']} at {state['source']}")


def verify_public(args: argparse.Namespace) -> None:
    state = load_state(args.state)
    destination = args.output
    tag = state.get("previous", {}).get("tag", state["tag"])
    validate_tag(tag, state["source"])
    base = f"https://github.com/{REPOSITORY}/releases/download/{tag}/"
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
    if latest["tag_name"] != tag or latest["draft"]:
        raise RuntimeError("The public latest release does not select this update")
    print("All six public downloads match the staged checksums")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("wait-main", "stage", "smoke", "publish", "verify-public"))
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--assets", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.command == "wait-main":
        wait_for_default_source()
    elif args.command == "stage":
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
