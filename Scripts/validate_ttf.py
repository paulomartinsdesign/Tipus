#!/usr/bin/env python3
"""Validate a TrueType font exported by Tipus against its .glyphs source.

Usage:
  .venv/bin/python Scripts/validate_ttf.py SOURCE.glyphs FONT.ttf
      [--master ID_OR_NAME] [--tolerance UNITS] [--ttx DIR] [--verbose]
      [--known GLYPH=REASON ...]

Checks:
  tables    every table decompiles and the font compiles again; values that
            fontTools recalculates (glyph and head bounds, hmtx lsb, hhea extents,
            maxp, OS/2 Unicode/code page ranges and average width) are unchanged.
  order     .notdef is glyph 0; the rest follow the source order, without
            non-exported glyphs. Renamed glyphs (uniXXXX, glyphN) are accepted.
  cmap      each exported glyph's Unicode values map to that glyph.
  widths    advance widths equal the source layer widths (rounded).
  outlines  each glyph stays within TOLERANCE units of the source outline, with
            components decomposed (two-way distance between densely sampled
            outlines), and its contours run clockwise as TrueType expects.
            Glyphs passed with --known are reported but do not fail (for
            features Tipus does not support yet).

The source is read with glyphsLib, independently of Tipus's parser.
Exit status is 0 when no check fails, 1 otherwise.
"""
import argparse
import io
import logging
import math
import os
import re
import sys
from collections import defaultdict

import glyphsLib
from ufo2ft.filters import loadFilters
from fontTools.pens.areaPen import AreaPen
from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont

STEP = 1.0  # sampling distance along outlines, in font units
DERIVED_NAME = re.compile(r"^(uni[0-9A-F]{4}|u[0-9A-F]{5}|glyph\d+)$")


class SamplePen(BasePen):
    """Collects points about STEP units apart along every segment."""

    def __init__(self, glyphSet=None):
        super().__init__(glyphSet)
        self.points = []
        self.start = None

    def _sample(self, controls, evaluate):
        length = sum(math.dist(a, b) for a, b in zip(controls, controls[1:]))
        n = max(1, math.ceil(length / STEP))
        self.points.extend(evaluate(i / n) for i in range(1, n + 1))

    def _moveTo(self, p):
        self.start = p
        self.points.append(p)

    def _lineTo(self, p):
        p0 = self._getCurrentPoint()
        self._sample([p0, p], lambda t: (p0[0] + (p[0] - p0[0]) * t, p0[1] + (p[1] - p0[1]) * t))

    def _curveToOne(self, p1, p2, p3):
        p0 = self._getCurrentPoint()

        def cubic(t):
            mt = 1 - t
            return tuple(mt**3 * a + 3 * mt * mt * t * b + 3 * mt * t * t * c + t**3 * d
                         for a, b, c, d in zip(p0, p1, p2, p3))
        self._sample([p0, p1, p2, p3], cubic)

    def _qCurveToOne(self, p1, p2):
        p0 = self._getCurrentPoint()

        def quad(t):
            mt = 1 - t
            return tuple(mt * mt * a + 2 * mt * t * b + t * t * c for a, b, c in zip(p0, p1, p2))
        self._sample([p0, p1, p2], quad)

    def _closePath(self):
        if self.start is not None and self._getCurrentPoint() != self.start:
            self._lineTo(self.start)


class GlyfGlyphs:
    """Glyph set over raw glyf data, so composite glyphs resolve their components
    without the hmtx lsb shift that fontTools' own glyph set applies."""

    def __init__(self, glyf):
        self.glyf = glyf

    def __getitem__(self, name):
        glyf = self.glyf

        class Drawable:
            def draw(self, pen):
                glyf[name].draw(pen, glyf)
        return Drawable()


def outline_points(draw, glyph_set=None):
    pen = SamplePen(glyph_set)
    draw(pen)
    return pen.points


def max_distance(points, others, cell=8.0):
    """Largest distance from a point in `points` to its nearest point in `others`."""
    if not points:
        return 0.0
    if not others:
        return math.inf
    grid = defaultdict(list)
    for p in others:
        grid[(math.floor(p[0] / cell), math.floor(p[1] / cell))].append(p)
    worst = 0.0
    for p in points:
        cx, cy = math.floor(p[0] / cell), math.floor(p[1] / cell)
        best, r = math.inf, 0
        # Grow square rings of cells until no closer point can exist.
        while best > (r - 1) * cell and r < 4096:
            for i in range(cx - r, cx + r + 1):
                for j in range(cy - r, cy + r + 1):
                    if max(abs(i - cx), abs(j - cy)) != r:
                        continue
                    for q in grid.get((i, j), ()):
                        best = min(best, math.dist(p, q))
            r += 1
        worst = max(worst, best)
    return worst


class Report:
    def __init__(self, verbose):
        self.failures = 0
        self.verbose = verbose

    def line(self, ok, name, message, details=()):
        if not ok:
            self.failures += 1
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}: {message}")
        for d in list(details)[: None if self.verbose else 8]:
            print(f"          {d}")
        if not self.verbose and len(details) > 8:
            print(f"          ... {len(details) - 8} more (--verbose)")


def check_tables(font_path, report):
    with open(font_path, "rb") as f:
        raw = f.read()
    font = TTFont(io.BytesIO(raw))
    problems = []
    try:
        for tag in font.keys():
            font[tag]
        buffer = io.BytesIO()
        font.save(buffer)
        TTFont(io.BytesIO(buffer.getvalue())).ensureDecompiled()
    except Exception as error:  # noqa: BLE001 - report any decoding error
        report.line(False, "tables", f"fontTools could not decompile/compile: {error}")
        return

    font = TTFont(io.BytesIO(raw))
    glyf, hmtx = font["glyf"], font["hmtx"]
    bounds = []
    for name in font.getGlyphOrder():
        g = glyf[name]
        if g.numberOfContours == 0:
            continue
        stored = (g.xMin, g.yMin, g.xMax, g.yMax)
        g.recalcBounds(glyf)
        if stored != (g.xMin, g.yMin, g.xMax, g.yMax):
            problems.append(f"glyf bbox of {name}: {stored}")
        if hmtx[name][1] != g.xMin:
            problems.append(f"hmtx lsb of {name}: {hmtx[name][1]} != xMin {g.xMin}")
        bounds.append((g.xMin, g.yMin, g.xMax, g.yMax))
    head = font["head"]
    if bounds:
        expected = (min(b[0] for b in bounds), min(b[1] for b in bounds),
                    max(b[2] for b in bounds), max(b[3] for b in bounds))
        if (head.xMin, head.yMin, head.xMax, head.yMax) != expected:
            problems.append(f"head bbox {(head.xMin, head.yMin, head.xMax, head.yMax)} != {expected}")

    def recalc(table, fields, action):
        stored = [getattr(table, f) for f in fields]
        action()
        for f, before in zip(fields, stored):
            if getattr(table, f) != before:
                problems.append(f"{table.tableTag}.{f}: stored {before}, fontTools {getattr(table, f)}")

    hhea, maxp, os2 = font["hhea"], font["maxp"], font["OS/2"]
    recalc(hhea, ["advanceWidthMax", "minLeftSideBearing", "minRightSideBearing", "xMaxExtent"],
           lambda: hhea.recalc(font))
    recalc(maxp, ["numGlyphs", "maxPoints", "maxContours"], lambda: maxp.recalc(font))
    recalc(os2, ["ulUnicodeRange1", "ulUnicodeRange2", "ulUnicodeRange3", "ulUnicodeRange4"],
           lambda: os2.recalcUnicodeRanges(font))
    recalc(os2, ["ulCodePageRange1", "ulCodePageRange2"], lambda: os2.recalcCodePageRanges(font))
    recalc(os2, ["xAvgCharWidth"], lambda: os2.recalcAvgCharWidth(font))
    report.line(not problems, "tables",
                f"{len(font.keys()) - 1} tables decompile and compile; recalculated values "
                + ("match" if not problems else "differ"), problems)


def load_source(source_path, master_key):
    gs_font = glyphsLib.GSFont(source_path)
    ufos = glyphsLib.to_ufos(gs_font, minimal=True)
    masters = list(gs_font.masters)
    index = 0
    if master_key:
        matches = [i for i, m in enumerate(masters) if master_key in (m.id, m.name)]
        if not matches:
            sys.exit(f"error: no master '{master_key}' in {source_path}")
        index = matches[0]
    skip = {g.name for g in gs_font.glyphs if not g.export}
    # The UFO's own pre-filters (glyphsLib's corner components, open corners), as
    # fontmake runs them before building the outlines.
    pre_filters, _ = loadFilters(ufos[index])
    for flt in pre_filters:
        flt(ufos[index])
    return ufos[index], masters[index].name, skip


def validate(source_path, font_path, master_key, tolerance, ttx_dir, verbose, known):
    logging.disable(logging.WARNING)
    ufo, master_name, skip = load_source(source_path, master_key)
    font = TTFont(font_path)
    upm = ufo.info.unitsPerEm or 1000
    tolerance = tolerance if tolerance is not None else upm / 1000 + 1.5
    source_order = ufo.lib.get("public.glyphOrder") or list(ufo.keys())
    exported = [n for n in source_order if n in ufo and n not in skip]
    expected = [".notdef"] + [n for n in exported if n != ".notdef"]
    order = font.getGlyphOrder()
    # COLR layer glyphs ("A.color0"…) follow the font's glyphs, as ufo2ft
    # builds them from color palette layers; they have no glyph of their own
    # in the source, so only their place in the order is checked.
    color_layers = set()
    if "COLR" in font:
        colr = font["COLR"]
        if colr.version == 0:
            for layers in colr.ColorLayers.values():
                color_layers.update(layer.name for layer in layers)
        else:
            table = colr.table
            if table.LayerRecordArray:
                color_layers.update(layer.LayerGlyph for layer in table.LayerRecordArray.LayerRecord)
            def collect(paint):
                if paint.Format == 10:  # PaintGlyph
                    color_layers.add(paint.Glyph)

            for record in table.BaseGlyphList.BaseGlyphPaintRecord:
                record.Paint.traverse(table, collect)
        color_layers.difference_update(expected)
        expected = expected + [n for n in order if n in color_layers]

    print(f"{os.path.basename(font_path)} ← {os.path.basename(source_path)} "
          f"(master {master_name}, {len(order)} glyphs)")
    report = Report(verbose)
    check_tables(font_path, report)

    # Glyph order, keeping a TTF name → source name map for the other checks.
    problems = []
    if len(order) != len(expected):
        problems.append(f"{len(order)} glyphs in the font, {len(expected)} expected")
    source_name = {}
    for ttf_name, src_name in zip(order, expected):
        if ttf_name == src_name or DERIVED_NAME.match(ttf_name):
            source_name[ttf_name] = src_name
        else:
            problems.append(f"{ttf_name} where {src_name} was expected")
    report.line(not problems, "order", f"{len(order)} glyphs, .notdef first", problems)
    for name in color_layers:
        source_name.pop(name, None)

    # cmap: every Unicode value of an exported glyph maps to it, as ufo2ft builds it
    # (a value two glyphs share goes to the first). Every Unicode subtable must agree
    # (format 4 covers only the BMP).
    subtables = [t for t in font["cmap"].tables if t.isUnicode()]
    cmap = font.getBestCmap() or {}
    problems, seen = [], set()
    for ttf_name, src_name in source_name.items():
        if src_name not in ufo:
            continue
        for u in ufo[src_name].unicodes:
            if u in seen:
                continue
            seen.add(u)
            for t in subtables:
                if (u <= 0xFFFF or t.format in (12, 13)) and t.cmap.get(u) != ttf_name:
                    problems.append(f"U+{u:04X} → {t.cmap.get(u)} in format {t.format}, expected {ttf_name}")
    stray = sorted(set(cmap) - seen)
    problems += [f"U+{u:04X} → {cmap[u]} is not in the source" for u in stray]
    report.line(not problems, "cmap", f"{len(cmap)} code points", problems)

    hmtx = font["hmtx"]
    problems = [f"{t}: {hmtx[t][0]} != {round(ufo[s].width)}" for t, s in source_name.items()
                if s in ufo and hmtx[t][0] != math.floor(ufo[s].width + 0.5)]
    report.line(not problems, "widths", f"{len(source_name)} advance widths", problems)

    # Outlines: two-way distance and TrueType (clockwise) direction. Glyphs are drawn
    # straight from glyf: fontTools' glyph set would shift them by the hmtx lsb.
    glyf = font["glyf"]
    raw = GlyfGlyphs(glyf)
    problems, worst, known_notes = [], (0.0, None), []
    for ttf_name, src_name in source_name.items():
        if src_name not in ufo:
            continue
        ours = outline_points(raw[ttf_name].draw, raw)
        theirs = outline_points(ufo[src_name].draw, ufo)
        distance = max(max_distance(ours, theirs), max_distance(theirs, ours))
        if src_name in known:
            known_notes.append(f"{ttf_name}: {distance:.2f} units from the source ({known[src_name]})")
            continue
        if distance > worst[0]:
            worst = (distance, ttf_name)
        if distance > tolerance:
            problems.append(f"{ttf_name}: {distance:.2f} units from the source")
        area = AreaPen(raw)
        raw[ttf_name].draw(area)
        if area.value > 0:
            problems.append(f"{ttf_name}: contours run counter-clockwise")
    where = f" in '{worst[1]}'" if worst[1] else ""
    report.line(not problems, "outlines",
                f"max deviation {worst[0]:.2f} units{where} (tolerance {tolerance:.2f})", problems)
    for note in known_notes:
        print(f"  known outlines: {note}")

    if ttx_dir:
        os.makedirs(ttx_dir, exist_ok=True)
        path = os.path.join(ttx_dir, os.path.splitext(os.path.basename(font_path))[0] + ".ttx")
        font.saveXML(path)
        print(f"  ttx   {path}")
    return report.failures


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("source", help=".glyphs source file")
    parser.add_argument("font", help="exported .ttf")
    parser.add_argument("--master", help="master id or name (default: first master)")
    parser.add_argument("--tolerance", type=float, help="max outline deviation (default: em/1000 + 1.5)")
    parser.add_argument("--ttx", metavar="DIR", help="also write a TTX dump to DIR")
    parser.add_argument("--verbose", action="store_true", help="list every problem")
    parser.add_argument("--known", action="append", default=[], metavar="GLYPH=REASON",
                        help="report this glyph's outline without failing (repeatable)")
    args = parser.parse_args()
    known = dict(item.split("=", 1) if "=" in item else (item, "known issue") for item in args.known)
    failures = validate(args.source, args.font, args.master, args.tolerance, args.ttx, args.verbose, known)
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
