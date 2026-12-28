#!/usr/bin/env python3
"""Compare the outlines and advance widths of two TrueType fonts.

Usage:
  .venv/bin/python Scripts/compare_ttf.py A.ttf B.ttf [--tolerance UNITS] [--verbose]

Glyphs are matched by Unicode value (through cmap), then by name, so production
names (uniXXXX) and source names compare. Outlines use the same two-way
distance as validate_ttf.py. Exit status 0 when every shared glyph is within
the tolerance (default 1.5 units) and has the same width.
"""
import argparse
import os
import sys

from fontTools.ttLib import TTFont

sys.path.insert(0, os.path.dirname(__file__))
from validate_ttf import GlyfGlyphs, max_distance, outline_points  # noqa: E402


def pairs(a, b):
    out = {}
    ca, cb = a.getBestCmap() or {}, b.getBestCmap() or {}
    for u, name in ca.items():
        if u in cb:
            out[name] = cb[u]
    for name in a.getGlyphOrder():
        if name not in out and name in b.getGlyphOrder():
            out[name] = name
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("a")
    parser.add_argument("b")
    parser.add_argument("--tolerance", type=float, default=1.5)
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    a, b = TTFont(args.a), TTFont(args.b)
    ga, gb = GlyfGlyphs(a["glyf"]), GlyfGlyphs(b["glyf"])
    problems, worst = [], (0.0, None)
    matched = pairs(a, b)
    for na, nb in matched.items():
        pa = outline_points(ga[na].draw, ga)
        pb = outline_points(gb[nb].draw, gb)
        d = max(max_distance(pa, pb), max_distance(pb, pa))
        if d > worst[0]:
            worst = (d, na)
        if d > args.tolerance:
            problems.append(f"{na}: {d:.2f} units apart")
        if a["hmtx"][na][0] != b["hmtx"][nb][0]:
            problems.append(f"{na}: width {a['hmtx'][na][0]} != {b['hmtx'][nb][0]}")
    label = f"{os.path.basename(args.a)} × {os.path.basename(args.b)}: {len(matched)} glyphs, " \
            f"max distance {worst[0]:.2f}" + (f" in '{worst[1]}'" if worst[1] else "")
    print(("  ok    " if not problems else "  FAIL  ") + label)
    for line in problems[: None if args.verbose else 8]:
        print(f"          {line}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
