"""Verify the Sync payload, build identity and source inventory."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import tarfile

PATCH = "KAIRO-Patch.tar.gz"
PREFIX = "kairo-modules/r6.5-system/"
ROOT = "kairo-modules/system/"
PROBE = ROOT + "assets/kairo-tag-deps/ffprobe.exe"
INFO = ROOT + "build-info.json"


def verify(directory, repo, snapshot_only=False):
    build = json.loads((directory / "build-record.json").read_text(encoding="utf-8"))
    path = directory / PATCH
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    if build["artifacts"] != {PATCH: {"bytes": path.stat().st_size, "sha256": digest}}:
        raise ValueError("Patch differs from build record")
    version = build["version"]
    marker = PREFIX + ".kairo-system-bridge"
    seen, payload, total = set(), {}, 0
    with tarfile.open(path, "r:gz") as archive:
        for member in archive:
            name = member.name
            if (not member.isfile() or name in seen or "\\" in name or ":" in name
                    or any(part in ("", ".", "..") for part in name.split("/"))
                    or not (name == "scripts/kairo.lua" or name.startswith(PREFIX))):
                raise ValueError(f"Unexpected patch entry {name}")
            seen.add(name)
            data = archive.extractfile(member).read()
            if name == marker:
                if data != (version + "\n").encode("ascii"):
                    raise ValueError("Wrong bridge version")
                continue
            rel = name.replace(PREFIX, ROOT, 1)
            payload[rel] = hashlib.sha256(data).hexdigest()
            total += len(data)
            if rel == INFO:
                info = json.loads(data)
                if (info["schema"] != 1 or info["version"] != version
                        or info["revision"] != build["source_revision"]
                        or info["modified"] is not build["dirty_qa_build"]):
                    raise ValueError("Wrong build identity")
            elif not snapshot_only and rel == PROBE:
                if gzip.decompress((repo / "tools/tags/ffprobe.exe.gz").read_bytes()) != data:
                    raise ValueError("Incorrect FFprobe payload")
            elif not snapshot_only and (repo / rel).read_bytes() != data:
                raise ValueError(f"Source differs at {rel}")
            if rel == ROOT + "assets/kairo-jams-peer" and not member.mode & 0o111:
                raise ValueError("Linux peer must be executable")
    if (marker not in seen or INFO not in payload or "scripts/kairo.lua" not in payload
            or payload != build["payload"] or len(payload) != build["application_files"]
            or total != build["application_bytes"]):
        raise ValueError("Payload inventory differs from build record")
    if not snapshot_only:
        sources = {f.relative_to(repo).as_posix() for f in (repo / ROOT).rglob("*")
                   if f.is_file() and "__pycache__" not in f.parts and f.suffix != ".pyc"}
        if (repo / "tools/tags/ffprobe.exe.gz").is_file():
            sources.add(PROBE)
        if sources | {INFO, "scripts/kairo.lua"} != set(payload):
            raise ValueError("Worktree inventory differs from patch")
    return {"version": version, "build": build, "archives": {PATCH: {"files": len(seen),
            "hashes_verified": len(payload)}}, "bridge": {"exact_source_payload": not snapshot_only,
            "files": len(seen), "single_tree": True}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--output", type=Path)
    parser.add_argument("--snapshot-only", action="store_true", help="Check recorded hashes without a live worktree")
    args = parser.parse_args()
    result = verify(args.directory, args.repo, args.snapshot_only)
    if args.output:
        args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result["archives"]))


if __name__ == "__main__":
    main()
