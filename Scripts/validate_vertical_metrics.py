"""Compare vertical positioning in the native OTF and TTF with fontmake."""
from importlib.util import find_spec
from pathlib import Path
from shutil import which
import json
import subprocess
import sys
from tempfile import TemporaryDirectory

from fontTools.designspaceLib import DesignSpaceDocument
from fontTools.pens.boundsPen import BoundsPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from glyphsLib import GSFont, to_ufos
from ufoLib2 import Font
import openstep_plist


def source_font():
    masters = [{"id": name, "name": name, "axesValues": [axis], "metricValues": [{"pos": 800}, {"pos": -200}],
                "customParameters": [{"name": "vheaVertTypoAscender", "value": 480 + axis // 2}]}
               for name, axis in [("Light", 0), ("Bold", 100)]]
    glyphs = []
    for name, code in [("A", 65), ("B", 66), ("space", 32)]:
        layers = []
        for master in masters:
            layer = {"layerId": master["id"], "width": 600}
            if code != 32:
                layer["shapes"] = [{"closed": 1, "nodes": [[0, 0, "l"], [0, 600, "l"], [400, 600, "l"], [400, 0, "l"]]}]
            if code == 65:
                layer.update(vertWidth=1100 if master["id"] == "Light" else 1300,
                             vertOrigin=40 if master["id"] == "Light" else -20)
            if code == 66 and master["id"] == "Bold":
                layer.update(vertWidth=800, vertOrigin=60)
            layers.append(layer)
        glyphs.append({"glyphname": name, "unicode": code, "layers": layers})
    glyphs[0]["kernBottom"] = "upper"
    glyphs[1]["kernTop"] = "lower"
    pairs = {master: {"@MMK_T_upper": {"@MMK_B_lower": value}}
             for master, value in [("Light", -81), ("Bold", -101)]}
    return {"kerningVertical": pairs, ".appVersion": "3300", ".formatVersion": 3, "familyName": "Vertical QA", "unitsPerEm": 1000,
            "axes": [{"name": "Weight", "tag": "wght"}], "metrics": [{"type": "ascender"}, {"type": "descender"}],
            "fontMaster": masters, "glyphs": glyphs, "instances": [
                {"name": name, "axesValues": [axis]} for name, axis in [("Light", 0), ("Medium", 50), ("Bold", 100)]]}


def check_kerning(font, weight, binary):
    # The synthetic font contains just one vertical class pair, no horizontal GPOS.
    expected = -81 - weight // 5
    features = font["GPOS"].table.FeatureList.FeatureRecord
    feature, = [f.Feature for f in features if f.FeatureTag == "vkrn"]
    index, = feature.LookupListIndex
    lookup = font["GPOS"].table.LookupList.Lookup[index]
    pair, = lookup.SubTable
    assert lookup.LookupType == 2 and pair.Format == 2
    assert pair.Coverage.glyphs == ["A"]
    first = pair.ClassDef1.classDefs.get("A", 0)
    second = pair.ClassDef2.classDefs["B"]
    record = pair.Class1Record[first].Class2Record[second]
    assert record.Value1.YAdvance == expected, (weight, record.Value1.YAdvance)
    if which("hb-shape"):
        for enabled in [False, True]:
            data = subprocess.check_output(["hb-shape", "--output-format=json", "--direction=ttb",
                                            f"--features=vkrn={int(enabled)}", f"--variations=wght={weight}",
                                            binary, "AB"])
            a, b = json.loads(data)
            assert a["ay"] == -(1100 + weight * 2 + (expected if enabled else 0)), (binary, a)
            assert b["ay"] == -(1000 - weight * 2), (binary, b)


def read_vertical(path, with_kerning=False):
    with TTFont(path) as font:
        if with_kerning:
            check_kerning(font, {"Light": 0, "Medium": 50, "Bold": 100}[path.stem.split("-")[-1]], path)
        glyphs = font.getGlyphSet()
        values = {}
        top_bearings, bottom_bearings, extents = [], [], []
        for name in font.getGlyphOrder():
            pen = BoundsPen(glyphs)
            glyphs[name].draw(pen)
            advance, tsb = font["vmtx"][name]
            origin = tsb + (int(pen.bounds[3]) if pen.bounds else 0)
            if pen.bounds:
                extent = origin - int(pen.bounds[1])
                top_bearings.append(tsb)
                bottom_bearings.append(advance - extent)
                extents.append(extent)
            if path.suffix == ".otf":
                assert font["VORG"][name] == origin, (path, name, origin)
            values[name] = (advance, origin)
        header = font["vhea"]
        assert header.advanceHeightMax == max(h for h, _ in values.values())
        assert header.minTopSideBearing == min(top_bearings, default=0)
        assert header.minBottomSideBearing == min(bottom_bearings, default=0)
        assert header.yMaxExtent == max(extents, default=0)
        return values, (header.ascent, header.descent, header.lineGap)


def check_variable(cli, path, dest):
    dest.mkdir()
    subprocess.run([cli, path, "--out", dest, "--format", "variable", "--backend", "fontmake",
                    "--python", sys.executable], check=True)
    binary, = dest.glob("*.ttf")
    with TTFont(binary) as font:
        assert "VVAR" in font
        for weight, a, b in [(0, (1100, 160), (1000, 200)), (50, (1200, 190), (900, 170)),
                             (100, (1300, 220), (800, 140))]:
            instance = instantiateVariableFont(font, {"wght": weight}, inplace=False)
            check_kerning(instance, weight, binary)
            assert (instance["vmtx"]["A"], instance["vmtx"]["B"]) == (a, b), weight


def check_sources(cli, path, directory):
    def save(source, target):
        subprocess.run([cli, source, "--save", target], check=True, stdout=subprocess.DEVNULL)

    def measurements(ufo):
        info = ufo.info
        return (info.openTypeVheaVertTypoAscender, info.openTypeVheaVertTypoDescender,
                info.openTypeVheaVertTypoLineGap, {g.name: (g.height, g.verticalOrigin) for g in ufo})

    designspace = directory / "Vertical.designspace"
    save(path, designspace)
    reference = GSFont(str(path))
    expected = {u.info.styleName: measurements(u) for u in to_ufos(reference)}
    masters = DesignSpaceDocument.fromfile(designspace).sources
    assert len(masters) == 2
    for master in masters:
        with Font.open(master.path) as ufo:
            assert measurements(ufo) == expected[master.styleName]
    saved = directory / "Reopened.glyphs"
    save(designspace, saved)
    reopened = GSFont(str(saved))
    assert [reopened.kerningVertical[m.id] for m in reopened.masters] == [
        reference.kerningVertical[m.id] for m in reference.masters]
    for glyph in reference.glyphs:
        layers = reopened.glyphs[glyph.name].layers
        assert [(l.vertWidth, l.vertOrigin) for l in layers] == [(l.vertWidth, l.vertOrigin) for l in glyph.layers]
    # An external edit to an inherited value must win. Include an explicit
    # zero origin, a non-default typographic ascender and a sparse layer.
    with Font.open(masters[0].path) as edited:
        edited.info.openTypeOS2TypoAscender = 865
        edited.info.openTypeOS2TypoDescender = -235
        edited["B"].height = 940.5
        edited["B"].verticalOrigin = 720.25
        edited["B"].lib["org.example.flag"] = "keep"
        layer = edited.layers.newLayer("Sketch")
        alternate = layer.newGlyph("A")
        alternate.width, alternate.height, alternate.verticalOrigin = 600, 1111, 865
        external = directory / "External.ufo"
        edited.save(external)
    imported = directory / "Imported.glyphs"
    save(external, imported)
    font = GSFont(str(imported))
    assert (font.glyphs["B"].layers[0].vertWidth, font.glyphs["B"].layers[0].vertOrigin) == (940.5, 144.75)
    assert next(l for l in font.glyphs["A"].layers if l.name == "Sketch").vertOrigin == 0
    assert font.glyphs["space"].layers[0].vertWidth is None
    second = directory / "Second.ufo"
    save(imported, second)
    with Font.open(second) as ufo:
        assert (ufo["B"].height, ufo["B"].verticalOrigin) == (940.5, 720.25)
        assert ufo["B"].lib["org.example.flag"] == "keep"
        assert (ufo["space"].height, ufo["space"].verticalOrigin) == (1100, 865)
        assert (ufo.layers["Sketch"]["A"].height, ufo.layers["Sketch"]["A"].verticalOrigin) == (1111, 865)
    print("Vertical metrics verified in two designspace sources and an externally edited UFO")
    return saved


def check(cli, directory):
    doc = source_font()
    path = directory / "Vertical.glyphs"
    path.write_text(openstep_plist.dumps(doc))
    reopened = check_sources(cli, path, directory)
    backends = ["native", "fontmake"] if find_spec("fontmake") else ["native"]
    for fmt in ["ttf", "otf"]:
        results = {}
        for backend in backends:
            dest = directory / f"{fmt}-{backend}"
            dest.mkdir()
            subprocess.run([cli, path, "--out", dest, "--format", fmt, "--backend", backend, "--python", sys.executable],
                           check=True, capture_output=True)
            results[backend] = {p.stem: read_vertical(p, with_kerning=True) for p in dest.glob("*." + fmt)}
        if "fontmake" in results:
            assert results["native"] == results["fontmake"], (fmt, results)
        assert len(results["native"]) == 3
        values, header = results["native"]["VerticalQA-Medium"]
        assert values["A"] == (1200, 790) and values["B"] == (900, 770)
        assert values["space"] == (1000, 800) and header == (505, -500, 1000)
    if "fontmake" in backends:
        check_variable(cli, path, directory / "variable")
        check_variable(cli, reopened, directory / "variable-roundtrip")
    assert path.read_text() == openstep_plist.dumps(doc)
    doc.pop("kerningVertical")
    doc["glyphs"][0].pop("kernBottom")
    doc["glyphs"][1].pop("kernTop")
    # Fonts with only horizontal design data keep their original table set.
    for glyph in doc["glyphs"]:
        for layer in glyph["layers"]:
            layer.pop("vertWidth", None)
            layer.pop("vertOrigin", None)
    path.write_text(openstep_plist.dumps(doc))
    for fmt in ["otf", "ttf"]:
        binary = directory / ("Horizontal." + fmt)
        subprocess.run([cli, path, binary], check=True, capture_output=True)
        with TTFont(binary) as font:
            assert {"vmtx", "vhea", "VORG"}.isdisjoint(font.keys())
    # A complete vhea parameter set on its own also identifies vertical fonts.
    # A synthesized .notdef uses the master's line height; source glyphs use
    # the typographic ascender and descender for their default advances.
    master = doc["fontMaster"][0]
    for name, value in [("vheaVertDescender", -410), ("vheaVertLineGap", 0),
                        ("typoAscender", 850), ("typoDescender", -220)]:
        master["customParameters"].append({"name": name, "value": value})
    path.write_text(openstep_plist.dumps(doc))
    for fmt in ["ttf", "otf"]:
        binary = directory / ("ParameterOnly." + fmt)
        subprocess.run([cli, path, binary, master["id"]], check=True, capture_output=True)
        values, header = read_vertical(binary)
        assert header == (480, -410, 0)
        assert values["A"] == (1070, 850) and values[".notdef"] == (1000, 850)
    print(f"Vertical metrics and vkrn verified in {6 * len(backends)} instance exports and four controls")


if __name__ == "__main__":
    with TemporaryDirectory() as tmp:
        check(Path(sys.argv[1]).resolve(), Path(tmp))
