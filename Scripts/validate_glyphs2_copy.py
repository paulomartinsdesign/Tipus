"""Compare original bytes and all source values after real Glyphs 2 edits.

Usage: .venv/bin/python Scripts/validate_glyphs2_copy.py PROBE SOURCE ...
Build PROBE with Scripts/check_glyphs2_copy.swift against TipusCore.
"""
import subprocess
import sys
from pathlib import Path
from shutil import copyfile
from tempfile import TemporaryDirectory

import openstep_plist


def verify(probe, source):
    with TemporaryDirectory(prefix="tipus-legacy-") as tmp:
        original = Path(tmp) / "Original.glyphs"
        edited = Path(tmp) / "Edited.glyphs"
        copyfile(source, original)
        result = subprocess.run([probe, original, edited], capture_output=True, text=True, timeout=180)
        assert result.returncode == 0, result.stderr[-450:]
        assert original.read_bytes() == source.read_bytes() == (Path(tmp) / "NoChange.glyphs").read_bytes()
        expected = openstep_plist.loads(original.read_text(encoding="utf-8-sig"), use_numbers=True)
        expected["familyName"] = str(expected.get("familyName", "Untitled")) + " QA"
        if expected.get("glyphs"):
            layer = expected["glyphs"][0]["layers"][0]
            layer["width"] = float(layer.get("width", 600)) + 3.25
        actual = openstep_plist.loads(edited.read_text(encoding="utf-8-sig"), use_numbers=True)
        assert actual == expected, [key for key in actual.keys() | expected.keys() if actual.get(key) != expected.get(key)]


if __name__ == "__main__":
    probe, sources = Path(sys.argv[1]).resolve(), [Path(path) for path in sys.argv[2:]]
    assert sources
    failed = 0
    for path in sorted(sources, key=lambda p: p.stat().st_size):
        try:
            verify(probe, path)
            print("pass", path.name, flush=True)
        except Exception as error:
            print("FAIL", path.name, str(error)[:240], flush=True)
            failed += 1
    print(f"Glyphs 2 sources: {len(sources) - failed}/{len(sources)}")
    sys.exit(bool(failed))
