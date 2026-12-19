"""Build the Windows tag writer using the .NET Framework x64 compiler."""
from pathlib import Path
import hashlib
import json
import os
import subprocess

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "kairo-modules/system/assets"
SOURCE = ROOT / "tools/tags"


def main():
    compiler = Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    output = ASSETS / "kairo-tags.exe"
    dll = ASSETS / "kairo-tag-deps/TagLibSharp.dll"
    sources = sorted(SOURCE.glob("*.cs"))
    subprocess.run([compiler, "/nologo", "/optimize+", "/warnaserror+", "/platform:x64",
                    "/target:exe", "/main:TagEditorBootstrap", "/r:System.Web.Extensions.dll",
                    "/r:System.Xml.Linq.dll", "/r:" + str(dll), "/out:" + str(output), *sources], check=True)
    files = [*sources, Path(__file__).resolve(), output, SOURCE / "ffprobe.exe.gz"]
    for directory in ("kairo-tag-deps", "kairo-matroska"):
        files.extend((ASSETS / directory).glob("*"))
    record = {p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in files}
    (ASSETS / "kairo-tags.build.json").write_bytes((json.dumps(record, indent=2, sort_keys=True) + "\n").encode())


if __name__ == "__main__":
    main()
