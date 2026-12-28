"""Compares the background layers of Tipus's UFO sources with glyphsLib's.

Usage: .venv/bin/python -I Scripts/compare_ufo_backgrounds.py FONT.glyphs OURS_DIR REF_DIR
OURS_DIR holds the UFOs from `TipusExport FONT.glyphs --sources OURS_DIR`;
REF_DIR is filled by glyphsLib. Prints the glyph counts and every difference.
"""
import sys, glob, os, ufoLib2, glyphsLib
src, ours, ref = sys.argv[1:4]
glyphsLib.build_masters(src, ref, designspace_path=os.path.join(ref, "x.designspace"))
def summary(path):
    out = {}
    for ufo in sorted(glob.glob(os.path.join(path, "*.ufo"))):
        f = ufoLib2.Font.open(ufo)
        style = f.info.styleName
        for layer in f.layers:
            if not layer.name.endswith("background"): continue
            for g in layer:
                pts = sorted((round(p.x), round(p.y)) for c in g.contours for p in c.points)
                out[(style, layer.name, g.name)] = (len(g.contours), pts, len(g.components))
    return out
a, b = summary(ours), summary(ref)
print("ours", len(a), "ref", len(b))
for k in sorted(set(a) | set(b)):
    if a.get(k) != b.get(k): print("DIFF", k, a.get(k, "missing")[:1] if k in a else "missing", b.get(k, "missing")[:1] if k in b else "missing")
