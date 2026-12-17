#!/usr/bin/env python3
"""Build only KAIRO's short-lived x64 Windows file-drag worker with pinned Zig."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile

from build_tray import ASSETS, COMPILE_FLAGS, LIBRARIES, LINK_FLAGS, ROOT, normalize_and_inspect, sha256


def build(zig: Path) -> None:
    zig_path = str(zig.resolve(strict=True))
    version = (ROOT / "VERSION").read_text(encoding="ascii").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Cannot build drag helper without an exact release version")
    compiler = subprocess.check_output([zig_path, "version"], text=True, cwd=ROOT).strip()
    if compiler != "0.13.0":
        raise ValueError("The Windows drag worker requires pinned Zig 0.13.0")
    source = ASSETS / "drag.c"
    output = ASSETS / "kairo-drag.exe"
    libraries = [*LIBRARIES, "-lole32"]
    flags = [*COMPILE_FLAGS[:-1], source.relative_to(ROOT).as_posix()]
    numeric = version.replace(".", ",") + ",0"
    with tempfile.TemporaryDirectory(prefix="kairo-drag-link-") as tmp:
        scratch = Path(tmp)
        resource = scratch / "version.rc"
        resource.write_text(f'''1 VERSIONINFO
FILEVERSION {numeric}
PRODUCTVERSION {numeric}
FILEOS 0x40004
FILETYPE 1
BEGIN
 BLOCK "StringFileInfo"
 BEGIN
  BLOCK "040904B0"
  BEGIN
   VALUE "CompanyName", "KAIRO"
   VALUE "ProductName", "KAIRO Media Player"
   VALUE "FileDescription", "KAIRO File Drag"
   VALUE "FileVersion", "{version}"
   VALUE "ProductVersion", "{version}"
   VALUE "InternalName", "kairo-drag"
   VALUE "OriginalFilename", "kairo-drag.exe"
  END
 END
 BLOCK "VarFileInfo"
 BEGIN
  VALUE "Translation", 0x409, 1200
 END
END
''', encoding="ascii")
        obj = scratch / "drag.obj"
        exe = scratch / "kairo-drag.exe"
        subprocess.run([zig_path, *flags, "-o", str(obj)], cwd=ROOT, check=True)
        subprocess.run([zig_path, *LINK_FLAGS, str(obj), str(resource), *libraries, "-femit-bin=" + str(exe)], cwd=ROOT, check=True)
        imports = normalize_and_inspect(exe, libraries)
        output.write_bytes(exe.read_bytes())
    source_paths = [source, ROOT / "VERSION", ROOT / "tools/build_tray.py", Path(__file__).resolve()]
    receipt = {
        "compiler": "Zig " + compiler, "version": version, "target": "x86_64-windows-gnu",
        "arguments": {"compile": flags, "link": LINK_FLAGS + ["<drag.obj>", "<version.rc>"] + libraries},
        "normalization": "PE COFF timestamp set to zero",
        "source_sha256": {p.relative_to(ROOT).as_posix(): sha256(p) for p in source_paths},
        "output": output.relative_to(ROOT).as_posix(), "output_sha256": sha256(output),
        "output_bytes": output.stat().st_size, "imports": imports,
    }
    (ASSETS / "kairo-drag.build.json").write_text(json.dumps(receipt, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    print(f"Windows file drag {version}: {receipt['output_sha256']}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", type=Path, required=True, help="Path to verified Zig 0.13.0")
    build(parser.parse_args().zig)
