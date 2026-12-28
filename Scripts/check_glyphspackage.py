"""Checks that glyphsLib reads each .glyphspackage the same as the .glyphs next to it.

Usage: check_glyphspackage.py DIR  (the self-test's format output folder)
"""
import sys
from pathlib import Path

import glyphsLib

folder = Path(sys.argv[1])
failures = 0
for package in sorted(folder.glob("*.glyphspackage")):
    flat = package.with_suffix(".glyphs")
    a, b = glyphsLib.load(str(flat)), glyphsLib.load(str(package))
    same = glyphsLib.dumps(a) == glyphsLib.dumps(b)
    print(("ok  " if same else "FAIL") + f" {package.name}: {len(b.glyphs)} glyphs, {len(b.masters)} masters")
    failures += not same
sys.exit(1 if failures else 0)
