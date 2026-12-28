#!/usr/bin/env python3
"""Compare a .glyphs file with the copy Tipus saved from it.

Usage:
  .venv/bin/python Scripts/roundtrip_glyphs.py ORIGINAL.glyphs SAVED.glyphs [--verbose]

Both files are parsed with glyphsLib's own plist parser and compared as data
trees, so formatting (key order, quoting, indentation) does not matter. Allowed
differences: `.appVersion`; numbers that are equal within 1e-6 (or within 1e-3
for component scale/angle/slant, which Tipus recomputes from a matrix);
relative image paths resolving to the same file;
shape order within a layer (Tipus writes paths before components).
Exit status is 0 when nothing else differs.
"""
from pathlib import Path
import argparse
import sys

from glyphsLib.parser import Parser

IGNORED_ROOT_KEYS = {".appVersion"}
LOOSE_KEYS = {"scale", "angle", "slant", "pos"}


def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def canonical_shapes(shapes):
    """Shapes sorted so that paths/components order does not matter."""
    return sorted(shapes, key=lambda s: (0 if "nodes" in s else 1, repr(sorted(s.items()))))


def diff(a, b, path, out, key=None):
    if is_number(a) and is_number(b):
        tolerance = 1e-3 if key in LOOSE_KEYS else 1e-6
        if abs(a - b) > tolerance:
            out.append(f"{path}: {a} != {b}")
        return
    if isinstance(a, dict) and isinstance(b, dict):
        for k in sorted(set(a) | set(b)):
            if path == "" and k in IGNORED_ROOT_KEYS:
                continue
            if k not in a:
                out.append(f"{path}/{k}: added")
            elif k not in b:
                out.append(f"{path}/{k}: missing")
            elif k == "shapes" and isinstance(a[k], list) and isinstance(b[k], list):
                diff(canonical_shapes(a[k]), canonical_shapes(b[k]), f"{path}/{k}", out, k)
            else:
                diff(a[k], b[k], f"{path}/{k}", out, k)
        return
    if isinstance(a, (list, tuple)) and isinstance(b, (list, tuple)):
        if len(a) != len(b):
            out.append(f"{path}: {len(a)} items != {len(b)}")
            return
        for i, (x, y) in enumerate(zip(a, b)):
            label = x.get("glyphname") or x.get("name") if isinstance(x, dict) else None
            diff(x, y, f"{path}[{label or i}]", out, key)
        return
    if a != b:
        out.append(f"{path}: {a!r} != {b!r}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("original")
    parser.add_argument("saved")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    with open(args.original, encoding="utf-8") as f:
        a = Parser().parse(f.read())
    with open(args.saved, encoding="utf-8") as f:
        b = Parser().parse(f.read())
    for data, filename in [(a, args.original), (b, args.saved)]:
        directory = Path(filename).resolve().parent
        for glyph in data.get("glyphs", []):
            for layer in glyph.get("layers", []):
                for part in (layer, layer.get("background", {})):
                    image = part.get("backgroundImage", {})
                    if image.get("imagePath"):
                        image["imagePath"] = str((directory / image["imagePath"]).resolve())
    out = []
    diff(a, b, "", out)
    name = args.original.rsplit("/", 1)[-1]
    if not out:
        print(f"  ok    round-trip: {name} saved without data changes")
        return 0
    print(f"  FAIL  round-trip: {name}: {len(out)} differences")
    for line in out[: None if args.verbose else 12]:
        print(f"          {line}")
    if len(out) > 12 and not args.verbose:
        print(f"          ... {len(out) - 12} more (--verbose)")
    return 1


if __name__ == "__main__":
    sys.exit(main())
