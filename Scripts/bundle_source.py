"""Fingerprint the build inputs, including uncommitted work, without local paths."""
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def source_digest():
    inputs = [ROOT / name for name in ("Package.swift", "build-app.sh", "LICENSE", "THIRD_PARTY.md",
              "Scripts/swift_build.sh", "Scripts/bundle_source.py", "Scripts/validate_tipus_bundle.py",
              "Scripts/validate_quicklook.py", "Scripts/replace_local_bundle.py")]
    inputs.extend((ROOT / "Sources").rglob("*.swift"))
    inputs.extend((ROOT / "Support").glob("*.plist"))
    inputs.extend((ROOT / "Support").glob("*.entitlements"))
    inputs.append(ROOT / "Support/AppIcon.icns")
    inputs.extend((ROOT / "LICENSES").glob("*.txt"))
    result = hashlib.sha256()
    for path in sorted(inputs):
        result.update(path.relative_to(ROOT).as_posix().encode("utf-8") + b"\0")
        result.update(hashlib.sha256(path.read_bytes()).digest())
    return result.hexdigest()


if __name__ == "__main__":
    print(source_digest())
