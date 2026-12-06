"""Re-extract the exact app and custom Assimp source from the original debug APK.

Usage: python tools/recover_from_apk.py path/to/original.apk output-directory
This script does not execute APK code. It refuses to overwrite existing files.
"""
import argparse
import hashlib
import re
from pathlib import Path
from zipfile import ZipFile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("apk", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()

def uint(data, i):
    x = data[i]
    if x < 128:
        return x, i + 1
    if x < 192:
        return ((x & 63) << 8) | data[i + 1], i + 2
    return ((x & 63) << 24) | int.from_bytes(data[i+1:i+4], "big"), i + 4

def write(name, data):
    path = args.output / name
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("xb") as out:
        out.write(data)
    print(name, len(data), hashlib.sha256(data).hexdigest())

with ZipFile(args.apk) as z:
    kernel = z.read("assets/flutter_assets/kernel_blob.bin")
    patterns = [
        (rb"file:///[^\x00-\x20]*?/manas3dmodelapp/(lib/[a-zA-Z0-9_./-]+?\.dart)", ""),
        (rb"file:///[^\x00-\x20]*?/assimp\.dart-[0-9a-f]+/(lib/[a-zA-Z0-9_./-]+?\.dart)", "third_party/assimp.dart/"),
    ]
    for pattern, prefix in patterns:
        found = set()
        for m in re.finditer(pattern, kernel):
            i, j = m.span()
            name = prefix + m.group(1).decode()
            if name in found or i < 1 or kernel[i-1] != len(m.group()):
                continue
            if ".." in Path(name).parts:
                continue
            size, offset = uint(kernel, j)
            raw = kernel[offset:offset+size]
            if len(raw) != size or size < 5 or b"\0" in raw:
                continue
            try:
                raw.decode("utf-8")
            except UnicodeDecodeError:
                continue
            write(name, raw)
            found.add(name)
        if not found:
            raise SystemExit(f"No embedded source found for {pattern!r}")
    write("android/app/src/main/jniLibs/arm64-v8a/libassimp.so",
          z.read("lib/arm64-v8a/libassimp.so"))
    for name in z.namelist():
        if name.startswith("res/mipmap-") and name.endswith("/ic_launcher.png"):
            write("android/app/src/main/" + name.replace("-v4", ""), z.read(name))
