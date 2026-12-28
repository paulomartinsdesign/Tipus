"""Compares the COLR/CPAL tables, glyph order, areas and advances of two TTFs.

Usage: .venv/bin/python -I Scripts/compare_colr.py OURS.ttf REFERENCE.ttf
(reference: fontmake -g FONT.glyphs -o ttf).
"""
import sys
from fontTools.ttLib import TTFont
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.areaPen import AreaPen
def dump(path):
    f = TTFont(path); gs = f.getGlyphSet()
    c = f['COLR']
    layers = {k: [(l.name, l.colorID) for l in v] for k, v in c.ColorLayers.items()}
    pal = [[tuple(x) for x in p] for p in f['CPAL'].palettes]
    shapes = {}
    for n in f.getGlyphOrder():
        p = AreaPen(gs); gs[n].draw(p)
        shapes[n] = (round(p.value), f['hmtx'][n][0])
    return f.getGlyphOrder(), layers, pal, shapes
a, b = dump(sys.argv[1]), dump(sys.argv[2])
for label, x, y in zip(["order", "COLR", "CPAL", "areas+advances"], a, b):
    print(label, "OK" if x == y else f"DIFF\n  ours {x}\n  ref  {y}")
