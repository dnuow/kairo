#!/usr/bin/env python3
"""Cross-build the Windows tray and sound helpers with pinned Zig 0.13.0."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "kairo-modules/system/assets"
COMPILE_FLAGS = [
    "cc", "-target", "x86_64-windows-gnu", "-c", "-Os",
    "-ffreestanding", "-fno-stack-protector", "-funwind-tables",
    "-fasynchronous-unwind-tables", "-Wall", "-Wextra", "-Werror",
    "kairo-modules/system/assets/tray.c",
]
LINK_FLAGS = [
    "build-exe", "-target", "x86_64-windows-gnu", "-O", "ReleaseSmall",
    "-fentry=entry", "--subsystem", "windows", "--stack", "1048576",
    "--image-base", "0x140000000", "-fsingle-threaded", "-fno-compiler-rt", "-fstrip",
]
LIBRARIES = ["-lkernel32", "-luser32", "-lshell32"]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def normalize_and_inspect(binary: Path, libraries):
    """Verify the real PE headers/imports and normalize only the COFF timestamp."""
    data = bytearray(binary.read_bytes())
    if data[:2] != b"MZ":
        raise ValueError("Compiler did not produce a Windows executable")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0" or struct.unpack_from("<H", data, pe + 4)[0] != 0x8664:
        raise ValueError("Helper must be a Windows x86-64 PE")
    optional = pe + 24
    if struct.unpack_from("<H", data, optional)[0] != 0x20B or struct.unpack_from("<H", data, optional + 68)[0] != 2:
        raise ValueError("Helper must use PE32+ and the Windows GUI subsystem")
    if not struct.unpack_from("<I", data, optional + 136)[0]:
        raise ValueError("Windows x64 unwind metadata is missing")
    count = struct.unpack_from("<H", data, pe + 6)[0]
    sections = optional + struct.unpack_from("<H", data, pe + 20)[0]

    def offset(rva):
        for index in range(count):
            section = sections + index * 40
            size, address, raw_size, raw = struct.unpack_from("<IIII", data, section + 8)
            if address <= rva < address + max(size, raw_size):
                return raw + rva - address
        raise ValueError("PE import directory is outside its sections")

    imports = []
    descriptor = offset(struct.unpack_from("<I", data, optional + 120)[0])
    while any(data[descriptor:descriptor + 20]):
        name_offset = offset(struct.unpack_from("<I", data, descriptor + 12)[0])
        end = data.index(0, name_offset)
        imports.append(data[name_offset:end].decode("ascii"))
        descriptor += 20
    if {name.upper() for name in imports} != {lib[2:].upper() + ".DLL" for lib in libraries}:
        raise ValueError("Unexpected helper DLL dependencies: " + ", ".join(imports))
    # This unsigned helper contains no PE checksum or signature to invalidate.
    struct.pack_into("<I", data, pe + 8, 0)
    binary.write_bytes(data)
    return sorted(imports)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", default="zig", help="Path to the pinned Zig 0.13.0 executable")
    args = parser.parse_args()
    compiler = subprocess.check_output([args.zig, "version"], text=True).strip()
    if compiler != "0.13.0":
        raise SystemExit("Use Zig 0.13.0 so the checked-in helper build remains reproducible")
    for name, description in (("tray", "KAIRO Notification Area"), ("sound", "KAIRO Sound Effects")):
        build(args.zig, compiler, name, description)


def build(zig, compiler, name, description):
    output = ASSETS / f"kairo-{name}.exe"
    version = (ROOT / "VERSION").read_text().strip()
    numeric = version.replace(".", ",") + ",0"
    flags = COMPILE_FLAGS[:-1] + [f"kairo-modules/system/assets/{name}.c"]
    libraries = LIBRARIES if name == "tray" else ["-lkernel32", "-lshell32", "-lwinmm"]
    with tempfile.TemporaryDirectory(prefix="kairo-tray-build-") as temporary:
        candidate = Path(temporary) / output.name
        resource = Path(temporary) / "version.rc"
        resource.write_text(f"""1 VERSIONINFO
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
   VALUE "FileDescription", "{description}"
   VALUE "FileVersion", "{version}"
   VALUE "ProductVersion", "{version}"
   VALUE "InternalName", "kairo-{name}"
   VALUE "OriginalFilename", "{output.name}"
  END
 END
 BLOCK "VarFileInfo"
 BEGIN
  VALUE "Translation", 0x409, 1200
 END
END
""", encoding="ascii")
        object_file = Path(temporary) / f"{name}.obj"
        subprocess.run([zig, *flags, "-o", str(object_file)], cwd=ROOT, check=True)
        subprocess.run([zig, *LINK_FLAGS, str(object_file), str(resource), *libraries, "-femit-bin=" + str(candidate)], cwd=ROOT, check=True)
        imports = normalize_and_inspect(candidate, libraries)
        output.write_bytes(candidate.read_bytes())
    source_paths = [ASSETS / f"{name}.c", ROOT / "VERSION", Path(__file__).resolve()]
    if name == "tray":
        source_paths.append(ASSETS / "tray_labels.h")
    manifest = {
        "compiler": "Zig " + compiler,
        "target": "x86_64-windows-gnu",
        "arguments": {"compile": flags, "link": LINK_FLAGS + [f"<{name}.obj>", "<version.rc>"] + libraries},
        "normalization": "PE COFF timestamp set to zero",
        "source_sha256": {path.relative_to(ROOT).as_posix(): sha256(path) for path in source_paths},
        "output": output.relative_to(ROOT).as_posix(),
        "output_sha256": sha256(output),
        "output_bytes": output.stat().st_size,
        "imports": imports,
    }
    (ASSETS / f"kairo-{name}.build.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(f"Built {output.name}: {output.stat().st_size} bytes, SHA-256 {manifest['output_sha256']}")
    print("PE headers and DLL imports verified; Windows desktop execution is a separate release check.")


if __name__ == "__main__":
    main()
