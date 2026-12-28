"""Verify native static COLR v1 against fontmake and decode the web fonts."""
from copy import deepcopy
from io import BytesIO
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from fontTools.pens.boundsPen import BoundsPen
from fontTools.ttLib import TTFont
import openstep_plist

CLI = Path(sys.argv[1]).absolute()
FIXTURES = Path(__file__).resolve().parents[1] / "Fixtures" / "Color"
SOURCE = FIXTURES / "Gradients.glyphs"


def export(source, out, fmt="ttf", backend="native", web=False):
    cmd = [CLI, source, "--out", out, "--format", fmt, "--backend", backend,
           "--python", sys.executable, "--flavors", "plain,woff,woff2" if web else "plain"]
    run = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
    assert run.returncode == 0 and "backend: " + backend in run.stdout + run.stderr, (run.stdout, run.stderr)
    [file] = out.glob("*." + fmt)
    return file


def describe(font):
    """Read relative offsets, geometry, layer order and CPAL, independent of table layout."""
    assert font["COLR"].version == 1
    table = font["COLR"].table
    glyphs = font.getGlyphSet()

    def paint(p):
        if p.Format == 1:
            children = table.LayerList.Paint[p.FirstLayerIndex:p.FirstLayerIndex + p.NumLayers]
            assert len(children) == p.NumLayers
            return tuple(map(paint, children))
        if p.Format == 11:
            return 'component', p.Glyph
        if p.Format == 12:
            return 'matrix', tuple(getattr(p.Transform, k) for k in "xx yx xy yy dx dy".split()), paint(p.Paint)
        if p.Format == 14:
            return 'shift', (p.dx, p.dy), paint(p.Paint)
        if p.Format == 10:
            pen = BoundsPen(glyphs)
            glyphs[p.Glyph].draw(pen)
            return p.Glyph, pen.bounds, font["hmtx"][p.Glyph], paint(p.Paint)
        if p.Format == 2:
            return "solid", p.PaletteIndex, p.Alpha
        assert p.Format in (4, 6), p.Format
        coords = "x0 y0 x1 y1 x2 y2" if p.Format == 4 else "x0 y0 r0 x1 y1 r1"
        line = p.ColorLine
        return (p.Format, tuple(getattr(p, k) for k in coords.split()), line.Extend,
                tuple((s.StopOffset, s.PaletteIndex, s.Alpha) for s in line.ColorStop))

    layers = {r.BaseGlyph: paint(r.Paint) for r in table.BaseGlyphList.BaseGlyphPaintRecord}
    palettes = font["CPAL"].palettes
    # Decode and rebuild, including the optional v0 records.
    font.flavor = None
    output = BytesIO()
    font.save(output)
    output.seek(0)
    with TTFont(output) as rebuilt:
        assert rebuilt["COLR"].table.BaseGlyphList.BaseGlyphCount == len(layers)
        assert rebuilt["CPAL"].palettes == palettes
    return layers, palettes


def read(path):
    with TTFont(path) as font:
        return describe(font)


def write(root, name, source):
    path = root / (name + ".glyphs")
    path.write_text(openstep_plist.dumps(source))
    return path


def verify_components(root, source):
    data = deepcopy(source)

    def add(name, shapes):
        glyph = deepcopy(data["glyphs"][0])
        glyph.update(glyphname=name, unicode=ord(name))
        glyph["layers"][1].update(layerId="paint-" + name, shapes=shapes)
        data["glyphs"].append(glyph)

    add("C", [dict(ref="A")])
    add("D", [dict(ref="B", pos=[45, -50])])
    add("E", [dict(ref="C", pos=[550, 80], scale=[-0.5, 0.75])])
    add("F", [dict(ref="D", pos=[420, 0], angle=90), dict(ref="E", pos=[0, 60])])
    add("G", [])
    data["glyphs"][-1]["layers"].pop()
    add("H", [dict(ref="G", pos=[12, -30])])
    path = write(root, "components", data)
    for fmt in ("ttf", "otf"):
        reference = read(export(path, root / ("components-ref-" + fmt), fmt, "fontmake"))
        paints = reference[0]
        assert paints["C"] == ("component", "A")
        assert paints["D"] == ("shift", (45, -50), ("component", "B"))
        assert paints["E"] == ("matrix", (-0.5, 0, 0, 0.75, 550, 80), ("component", "C"))
        assert paints["F"][0] == ("matrix", (0, 1, -1, 0, 420, 0), ("component", "D"))
        assert paints["H"][3] == ("solid", 65535, 1)
        file = export(path, root / ("components-" + fmt), fmt, web=True)
        for ext in (fmt, "woff", "woff2"):
            out = read(file.with_suffix("." + ext))
            assert out == reference, (ext, out, reference)
        print(f"  ok    {fmt}, WOFF, WOFF2 nested transforms, foreground component and shared paints match fontmake")

    # Between paths of the same color a component must stay in the middle.
    shape = data["glyphs"][0]["layers"][1]["shapes"][1]
    add("I", [shape, dict(ref="D", pos=[0.25, -5.5]), shape])
    data["instances"] = [dict(name="Proof", axesValues=[])]
    file = export(write(root, "order", data), root / "order")
    stack = read(file)[0]["I"]
    assert stack[0][0] == "I.color0" and stack[2][0] == "I.color2"
    assert stack[1] == ("matrix", (1, 0, 0, 1, 0.25, -5.5), ("component", "D")), stack
    print("  ok    fractional translation and source order between matching fills in a static instance")


def verify(root):
    for fmt in ("ttf", "otf"):
        native = export(SOURCE, root / fmt, fmt, web=True)
        reference = export(SOURCE, root / ("ref-" + fmt), fmt, "fontmake")
        expected = read(reference)
        assert expected[0]["A"][0][3][:2] == (4, (50, 0, 550, 700, 750, -500))
        assert expected[0]["B"][3][:2] == (6, (300, 350, 0, 300, 350, 430))
        assert expected[0]["A"][1][3] == ("solid", 3, 1)
        for extension in (fmt, "woff", "woff2"):
            actual = read(native.with_suffix("." + extension))
            assert actual == expected, (extension, actual, expected)
        print(f"  ok    COLR v1 / CPAL {fmt}, WOFF, WOFF2 match fontmake (paint graph, stops, bounds and metrics)")

    source = openstep_plist.loads(SOURCE.read_text(), use_numbers=True)
    verify_components(root, source)
    mixed = deepcopy(source)
    legacy = openstep_plist.loads((FIXTURES / "ColorPalettes.glyphs").read_text(), use_numbers=True)
    mixed["customParameters"] = legacy["customParameters"]
    glyph = legacy["glyphs"][0]
    glyph.update(glyphname="C", unicode=67)
    mixed["glyphs"].append(glyph)
    mixed["instances"] = [dict(name="Proof", axesValues=[])]
    mixed_file = export(write(root, "mixed", mixed), root / "mixed")
    with TTFont(mixed_file) as font:
        colr = font["COLR"].table
        assert [r.BaseGlyph for r in colr.BaseGlyphRecordArray.BaseGlyphRecord] == ["C"]
        assert [(r.LayerGlyph, r.PaletteIndex) for r in colr.LayerRecordArray.LayerRecord] == [
            ("C.color0", 0), ("C.color1", 1)]
        layers, palettes = describe(font)
        assert layers["A"][0][3][3][1][1] == 3 and layers["A"][1][3] == ("solid", 5, 1)
        assert len(palettes) == 2 and all(p[2:] == expected[1][0] for p in palettes)
        assert [p[0].red for p in palettes] == [255, 0]
    print("  ok    active instance with v0 and v1 glyphs and two palettes")

    # No LayerList when every base has one paint. Check an open stroke
    # and a grouped pair of paths with a shared color line.
    single = deepcopy(source)
    a, b = single["glyphs"]
    shapes = a["layers"][1]["shapes"]
    shapes[:] = [dict(nodes=[[80, 90, "l"], [480, 90, "l"]], attr=dict(strokeWidth=40))]
    radial = b["layers"][1]["shapes"]
    extra = deepcopy(radial[0])
    extra["nodes"] = [[180, 100, "l"], [420, 100, "l"], [420, 300, "l"], [180, 300, "l"]]
    radial.append(extra)
    path = write(root, "single", single)
    with TTFont(export(path, root / "single")) as font:
        assert font["COLR"].table.LayerList is None
        assert font["glyf"]["B.color0"].numberOfContours == 2
        result = describe(font)
        assert result[0]["A"][1] == (80, 70, 480, 110)
        assert result[0]["A"][3] == ("solid", 65535, 1)
    assert read(export(path, root / "single-ref", backend="fontmake")) == result
    print("  ok    grouped paths, foreground stroke and single paints match fontmake")


with TemporaryDirectory(prefix="tipus-colr-") as directory:
    verify(Path(directory))
