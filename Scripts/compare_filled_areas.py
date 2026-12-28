"""Compares the filled area of every glyph of two TTFs (components decomposed,
outlines simplified with skia-pathops), e.g. a native export with overlaps
removed against fontmake's.

Usage: .venv/bin/python -I Scripts/compare_filled_areas.py OURS.ttf REFERENCE.ttf
"""
import sys
from fontTools.ttLib import TTFont
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.areaPen import AreaPen
import pathops
def info(path):
    f = TTFont(path); gs = f.getGlyphSet(); out = {}
    for n in f.getGlyphOrder():
        rec = DecomposingRecordingPen(gs); gs[n].draw(rec)
        p = pathops.Path(); rec.replay(p.getPen())
        p.simplify(fix_winding=True, keep_starting_points=False)
        a = AreaPen(); p.draw(a)
        g = f['glyf'][n]
        out[n] = (abs(a.value), g.numberOfContours)
    return out
a, b = info(sys.argv[1]), info(sys.argv[2])
bad = [(n, round(a[n][0]), round(b[n][0]), b[n][1]) for n in a if n in b and abs(a[n][0] - b[n][0]) > max(2, 0.002 * b[n][0])]
print(f"{len(a)} glyphs, filled-area mismatches: {len(bad)}", bad[:8])
