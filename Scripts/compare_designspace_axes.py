"""Compares the DesignSpace axes (tag, range, default, map) Tipus writes
with glyphsLib's for the same .glyphs file.

Usage: TipusExport FONT.glyphs --sources DIR
       .venv/bin/python -I Scripts/compare_designspace_axes.py FONT.glyphs DIR
"""
import sys, os, glob, glyphsLib
from fontTools.designspaceLib import DesignSpaceDocument
src, ours_dir = sys.argv[1], sys.argv[2]
ref = glyphsLib.to_designspace(glyphsLib.GSFont(src), minimal=True)
ours = DesignSpaceDocument.fromfile(glob.glob(os.path.join(ours_dir, "*.designspace"))[0])
def axes(d): return [(a.tag, a.minimum, a.default, a.maximum, [tuple(map(float, m)) for m in a.map]) for a in d.axes]
a, b = axes(ours), axes(ref)
print(os.path.basename(src), "OK" if a == b else f"DIFF\n  ours {a}\n  ref  {b}")
