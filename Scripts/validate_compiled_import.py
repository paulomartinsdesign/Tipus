"""Independent TTF import and re-export probe. Run with the development venv."""
from pathlib import Path
import json
import shutil
import subprocess
import sys
import tempfile

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont, newTable
from fontTools.ttLib.tables._k_e_r_n import KernTable_format_0
from glyphsLib import GSFont
from openstep_plist import loads


def fixtures(folder):
    names = [".notdef", "space", "A", "V", "T", "acute", "Aacute", "A.alt",
             "f", "i", "f_i", "u1F600", "circle"]
    builder = FontBuilder(1000, isTTF=True)
    builder.setupGlyphOrder(names)
    builder.setupCharacterMap({32: "space", 160: "space", 65: "A", 86: "V", 84: "T",
                               193: "Aacute", 102: "f", 105: "i", 0x1F600: "u1F600"})
    glyphs = {}
    for name in names:
        pen = TTGlyphPen(glyphs)
        if name == "Aacute":
            pen.addComponent("A", (1, 0, 0, 1, 0, 0))
            pen.addComponent("acute", (0.5, 0, 0, 0.5, 255, 710))
        elif name == "circle":
            pen.qCurveTo((0, 500), (200, 1000), (400, 500), (200, 0), None)
            pen.closePath()
        elif name != "space":
            pen.moveTo((60, 0))
            pen.lineTo((180, 690))
            pen.qCurveTo((220, 702), (310, 702), (340, 690))
            pen.lineTo((460, 0))
            pen.closePath()
        glyphs[name] = pen.glyph()
    builder.setupGlyf(glyphs)
    builder.setupHorizontalMetrics({n: (275, 0) if n == "space" else (527, glyphs[n].xMin) for n in names})
    builder.setupHorizontalHeader(ascent=850, descent=-230, lineGap=50)
    builder.setupNameTable({"familyName": "Tipus Probe", "styleName": "Bold",
                            "fullName": "Tipus Probe Bold", "psName": "TipusProbe-Bold",
                            "licenseDescription": "Test license", "copyright": "Copyright Tipus QA"})
    builder.setupOS2(sTypoAscender=790, sTypoDescender=-210, usWinAscent=1050, usWinDescent=255,
                     usWeightClass=700, fsType=4, sCapHeight=690, sxHeight=510)
    builder.setupPost()
    builder.setupMaxp()
    kern = newTable("kern")
    sub = KernTable_format_0()
    sub.kernTable = {("A", "V"): -15, ("A", "A"): 20}
    sub.coverage = 1
    sub.version = kern.version = 0
    kern.kernTables = [sub]
    builder.font["kern"] = kern
    builder.save(folder / "Legacy.TTF")
    # Stale bearing in a composite, with and without a fixed horizontal origin.
    for fixed in (False, True):
        probe = TTFont(folder / "Legacy.TTF", recalcBBoxes=False)
        probe["hmtx"].metrics["Aacute"] = (527, 80)
        probe["head"].flags = (probe["head"].flags & ~2) | (2 if fixed else 0)
        probe.save(folder / f"Offset{int(fixed)}.ttf")
    addOpenTypeFeaturesFromString(builder.font, """
        languagesystem DFLT dflt;
        feature kern {
            pos A V -82;
            pos [A Aacute] [T V] -45;
            pos T A -60;
        } kern;
        feature liga { sub f i by f_i; } liga;
        feature salt { sub A by A.alt; } salt;
    """)
    builder.save(folder / "TipusProbe-Bold.ttf")
    builder.setupPost(keepGlyphNames=False)
    builder.setupFvar([("wght", 100, 700, 900, "Weight")], [])
    builder.setupGvar({})
    builder.save(folder / "Variable.ttf")


def check_positioning(cli, folder):
    # Give two unencoded glyphs Hebrew code points. Include a second-only
    # adjustment, class pairs, and nonzero values in both halves of a pair.
    font = TTFont(folder / "Legacy.TTF")
    for table in font["cmap"].tables:
        if table.isUnicode():
            table.cmap.update({0x05D0: "A.alt", 0x05DC: "f_i"})
    addOpenTypeFeaturesFromString(font, """
        languagesystem latn dflt;
        languagesystem hebr dflt;
        feature kern {
            script latn; language dflt;
            lookup Base { pos A V -65; } Base;
            lookup Second { pos f <0 0 0 0> i <-30 0 0 0>; } Second;
            lookup Classes { pos [V T] <0 0 -9 0> [A Aacute] <5 -7 12 0>; } Classes;
            script hebr; language dflt;
            lookup RTL { pos A.alt <-80 0 -80 0> f_i <0 0 0 0>; } RTL;
        } kern;
    """)
    source, project = folder / "Pairs.ttf", folder / "Pairs.glyphs"
    font.save(source)
    original = source.read_bytes()
    subprocess.run([cli, source, "--save", project], check=True)
    data = loads(project.read_text(encoding="utf-8-sig"), use_numbers=True)
    master = data["fontMaster"][0]["id"]
    assert data["kerningLTR"][master] == {"A": {"V": -65}}
    assert data["kerningRTL"][master] == {"A.alt": {"f_i": -80}}
    rules = next(f["code"] for f in data["features"] if f["tag"] == "kern")
    assert "<-30 0 0 0>" in rules and rules.count("<5 -7 12 0>") == 4

    def positions(path, text):
        records = json.loads(subprocess.check_output(["hb-shape", path, text, "--output-format=json"]))
        return [(g["dx"], g["dy"], g["ax"], g["ay"]) for g in records]

    for backend in ("native", "fontmake"):
        output = folder / backend
        subprocess.run([cli, project, "--out", output, "--backend", backend,
                        "--python", sys.executable, "--overlaps", "keep"], check=True, timeout=60)
        copy = next(output.glob("*.ttf"))
        assert "GPOS" in TTFont(copy)
        if shutil.which("hb-shape"):
            for text in ("AV", "fi", "VA", "TÁ", "אל"):
                assert positions(source, text) == positions(copy, text), (backend, text)
    assert source.read_bytes() == original
    print("pass LTR, RTL, second-glyph and class positioning on both exporters")


def validate(cli, folder):
    fixtures(folder)
    check_positioning(cli, folder)
    for fixed in (False, True):
        source = folder / f"Offset{int(fixed)}.ttf"
        project = folder / "Offset.glyphs"
        subprocess.run([cli, source, "--save", project], check=True)
        base = GSFont(project).glyphs["Aacute"].layers[0].components[0]
        assert base.transform[4] == (0 if fixed else 20)
    for filename in ("Legacy.TTF", "Variable.ttf", "TipusProbe-Bold.ttf"):
        source = folder / filename
        original = source.read_bytes()
        project = folder / (filename + ".glyphs")
        subprocess.run([cli, source, "--save", project], check=True)
        font = TTFont(source)
        saved = GSFont(project)
        assert len(saved.masters) == 1 and saved.masters[0].ascender == 790
        assert len(saved.glyphs) == len(font.getGlyphOrder())
        assert {int(c, 16): i for i, g in enumerate(saved.glyphs) for c in g.unicodes} == {
            c: font.getGlyphID(name) for c, name in font.getBestCmap().items()}
        assert [g.layers[0].width for g in saved.glyphs] == [font["hmtx"][n][0] for n in font.getGlyphOrder()]
        assert saved.glyphs[10].unicode is None
        components = saved.glyphs["Aacute"].layers[0].components
        assert len(components) == 2 and components[0].name == "A"
        assert tuple(components[1].transform) == (0.5, 0, 0, 0.5, 255, 710)
        nodes = saved.glyphs[-1].layers[0].paths[0].nodes
        assert [n.type for n in nodes].count("offcurve") == 4
        assert [(n.position.x, n.position.y) for n in nodes if n.type == "qcurve"] == [(100, 250)]
        kern = saved.kerning[saved.masters[0].id]
        if filename == "Legacy.TTF":
            assert kern["A"]["V"] == -15 and kern["A"]["A"] == 20
        else:
            assert kern["A"]["V"] == -82 and kern["A"]["T"] == -45
            assert kern["Aacute"]["V"] == -45 and kern["T"]["A"] == -60
        assert source.read_bytes() == original
    rules = {feature.name: feature.code for feature in saved.features}
    assert rules["liga"] == "sub f i by f_i;" and rules["salt"] == "sub A by A.alt;"
    options = ["--backend", "native", "--python", sys.executable, "--overlaps", "keep"]
    for args in ([source], ["--save", source], ["--out", folder, *options]):
        refused = subprocess.run([cli, source, *args], capture_output=True)
        assert refused.returncode == 1 and b"outro destino" in refused.stderr, refused
        assert source.read_bytes() == original
    output = folder / "export"
    subprocess.run([cli, project, "--out", output, *options], check=True)
    copy = output / source.name
    compiled = TTFont(copy)
    assert compiled.getBestCmap() == font.getBestCmap()
    assert compiled["OS/2"].fsType == 4 and compiled["hhea"].lineGap == 50
    assert "GSUB" in compiled and "GPOS" in compiled
    if shutil.which("hb-shape"):
        for text in (["AVfi"], ["A", "--features=salt"]):
            assert subprocess.check_output(["hb-shape", source, *text]) == subprocess.check_output(
                ["hb-shape", copy, *text])
    print("pass compiled fonts, aliases, components, kerning, substitutions, original and re-export")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as scratch:
        validate(Path(sys.argv[1]).resolve(), Path(scratch))
