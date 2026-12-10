"""Stage the official x64 Vulkan loader beside the bundled Windows player."""
import argparse
import hashlib
import io
from pathlib import Path
import struct
import urllib.request
import zipfile

VERSION = "1.4.363.0"
URL = f"https://sdk.lunarg.com/sdk/download/{VERSION}/windows/VulkanRT-X64-{VERSION}-Components.zip"
SHA256 = "a25a927aa8b9f0371048f1861cf88ac3b9bc9b1fb332c42d897c8ab32695769a"


def stage(directory, archive):
    if hashlib.sha256(archive).hexdigest() != SHA256:
        raise ValueError("Official Vulkan archive checksum mismatch")
    prefix = f"VulkanRT-X64-{VERSION}-Components/"
    with zipfile.ZipFile(io.BytesIO(archive)) as source:
        loader = source.read(prefix + "x64/vulkan-1.dll")
        license_text = source.read(prefix + "VulkanRT-License.txt")
    pe_offset = struct.unpack_from("<I", loader, 0x3C)[0]
    if loader[:2] != b"MZ" or loader[pe_offset:pe_offset + 4] != b"PE\0\0" or struct.unpack_from("<H", loader, pe_offset + 4)[0] != 0x8664:
        raise ValueError("Expected an x64 Windows Vulkan loader")
    destination = directory / "bin"
    if not (destination / "mpv.exe").is_file():
        raise ValueError("The stage must already contain bin/mpv.exe")
    for name, data in {"vulkan-1.dll": loader, "VulkanRT-License.txt": license_text,
                       "VulkanRT-Source.txt": f"Vulkan loader {VERSION}\n{URL}\nArchive SHA-256: {SHA256}\n".encode("ascii")}.items():
        target = destination / name
        target.write_bytes(data)
        print(hashlib.sha256(data).hexdigest(), target.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--archive", type=Path, help="Previously downloaded official components ZIP")
    args = parser.parse_args()
    if args.archive:
        data = args.archive.read_bytes()
    else:
        with urllib.request.urlopen(URL, timeout=60) as response:
            data = response.read()
    stage(args.stage, data)
