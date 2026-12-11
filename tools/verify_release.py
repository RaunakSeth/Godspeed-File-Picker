"""Verify that an ARM64 release APK includes AOT code and both native libraries."""
import argparse
import hashlib
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def verify(path):
    with zipfile.ZipFile(path) as apk:
        assert apk.testzip() is None, "APK has a corrupt member"
        entries = set(apk.namelist())
        required = {
            "lib/arm64-v8a/libapp.so",
            "lib/arm64-v8a/libflutter.so",
            "lib/arm64-v8a/libassimp.so",
            "lib/arm64-v8a/libgodspeed_blend.so",
            "assets/flutter_assets/assets/viewer.js",
        }
        assert required <= entries, required - entries
        assert "assets/flutter_assets/kernel_blob.bin" not in entries, "Debug Flutter bundle found"
        native = apk.read("lib/arm64-v8a/libassimp.so")
        original = ROOT / "android/app/src/main/jniLibs/arm64-v8a/libassimp.so"
        assert native == original.read_bytes(), "The recovered Assimp library changed when packaged"
        assert apk.read("assets/flutter_assets/assets/viewer.js") == (ROOT / "assets/viewer.js").read_bytes()
    with path.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    print(f"{path.name}: {path.stat().st_size:,} bytes, SHA-256 {digest}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("apk", type=Path)
    verify(cli.parse_args().apk)
