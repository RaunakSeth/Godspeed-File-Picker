"""Generate only missing Gradle wrapper files using your installed Flutter SDK."""
import os
import pathlib
import shutil
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
flutter = shutil.which("flutter")
if not flutter:
    raise SystemExit("Install Flutter with Dart 3.8.1 (or compatible) first.")

with tempfile.TemporaryDirectory() as temp:
    sample = pathlib.Path(temp) / "wrapper_sample"
    subprocess.run([flutter, "create", "--no-pub", "--platforms=android",
                    "--project-name", "wrapper_sample", str(sample)], check=True)
    for relative in ("gradlew", "gradlew.bat", "gradle/wrapper/gradle-wrapper.jar"):
        source = sample / "android" / relative
        target = root / "android" / relative
        if not target.exists():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
            if relative == "gradlew":
                target.chmod(0o755)
print("Gradle wrapper ready. Run flutter pub get and flutter build apk --debug --target-platform android-arm64.")
