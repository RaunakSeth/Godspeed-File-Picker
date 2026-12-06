"""Check that recovered source, icon, and native-library bytes are unchanged."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / "recovery/checksums.json").read_text())
failed = []
for name, expected in manifest["recovered_files"].items():
    path = root / name
    if not path.is_file():
        failed.append(f"Missing: {name}")
        continue
    data = path.read_bytes()
    if len(data) != expected["bytes"] or hashlib.sha256(data).hexdigest() != expected["sha256"]:
        failed.append(f"Changed: {name}")
if failed:
    raise SystemExit("\n".join(failed))
print(f"Verified {len(manifest['recovered_files'])} extracted files.")
