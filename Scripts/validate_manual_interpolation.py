"""Check legacy instance factors, metadata, and the resulting static fonts."""
from hashlib import sha256
from importlib.util import find_spec
from pathlib import Path
from shutil import which
from tempfile import TemporaryDirectory
import json
import subprocess
import sys

import openstep_plist
from fontTools.pens.boundsPen import BoundsPen
from fontTools.ttLib import TTFont
from glyphsLib import GSFont


LIGHT, BOLD = ("11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222")
SETTINGS = dict(gridLength=3, gridSubDivision=2, keyboardIncrement=0.25, keyboardIncrementBig=7.5,
                keyboardIncrementHuge=72.125, disablesNiceNames="1", disablesAutomaticAlignment="0",
                keepAlternatesTogether="0")
DATA = {"test": {"locked": "0", "disabled": "1", "nested": ["1", 1, "007"]}}


def original():
    masters = []
    a, b = [], []
    for i, (mid, name) in enumerate([(LIGHT, "Light"), (BOLD, "Bold")]):
        masters.append(dict(id=mid, weight=name, weightValue=100 + 100 * i, ascender=800 + 80 * i,
                            capHeight=700 + 80 * i, xHeight=500 + 40 * i, descender=-200 - 20 * i))
        x, y, end = 100 + 40 * i, 400 + 400 * i, 300 + 200 * i
        nodes = [f"{x} 0 LINE", f"{x} {y} LINE", f"{end} {y} LINE", f"{end} 0 LINE"]
        a.append(dict(layerId=mid, width=500 + 200 * i, paths=[dict(closed=1, nodes=nodes)]))
        b.append(dict(layerId=mid, width=400 + 200 * i))
    shared = dict(interpolationWeight=150, manualInterpolation=1)
    instances = [
        dict(name="Control", interpolationWeight=150, instanceInterpolations={LIGHT: 1}),
        dict(name="Manual", instanceInterpolations={LIGHT: 0.75, BOLD: 0.25}, **shared),
        dict(name="Split", instanceInterpolations={LIGHT: "{0.75, 0.25}", BOLD: "{0.25, 0.75}"}, **shared),
        dict(name="Disabled", exports="0", manualInterpolation="1", isBold="1", isItalic="0",
             instanceInterpolations={LIGHT: "{1.125, 0.123456789}", BOLD: "{-0.125, 0.876543211}"},
             customParameters=[dict(name="locl", disabled="1", value="007")],
             widthClass="SemiCondensed", weightClass="ExtraBold", linkStyle="Manual", userData=DATA)
    ]
    return {".appVersion": "1350", "familyName": "Manual QA", "unitsPerEm": 1000,
            "versionMajor": 1, "versionMinor": 17, "designer": "João", "manufacturer": "Oficina",
            "designerURL": "https://example.org/design", "manufacturerURL": "https://example.org/",
            "copyright": "© 2026", "userData": DATA, "fontMaster": masters, "instances": instances,
            "glyphs": [dict(glyphname="A", unicode="0041", layers=a), dict(glyphname="B", unicode="0042", layers=b)],
            "kerning": {LIGHT: {"A": {"B": -20}}, BOLD: {"A": {"B": -60}}}, **SETTINGS}


def check_source(path):
    info = path / "fontinfo.plist" if path.is_dir() else path
    root = openstep_plist.loads(info.read_text(), use_numbers=True)
    assert root[".formatVersion"] == 3
    assert root["settings"] == {k: int(v) if isinstance(v, str) else v for k, v in SETTINGS.items()}
    assert root["userData"] == DATA
    assert not root.keys() & SETTINGS.keys()
    record = root["instances"][3]
    assert (record["manualInterpolation"], record["isBold"], record["isItalic"], record["exports"]) == (1, 1, 0, 0)
    assert record["instanceInterpolations"] == {LIGHT: [1.125, 0.123456789], BOLD: [-0.125, 0.876543211]}
    assert record["customParameters"] == [dict(name="locl", disabled=1, value="007")]
    assert record["userData"] == DATA and record["linkStyle"] == "Manual"
    assert (record["weightClass"], record["widthClass"]) == (800, 4)
    font = GSFont(str(path))
    assert (font.designer, font.manufacturer, font.copyright) == ("João", "Oficina", "© 2026")
    assert font.instances[2].instanceInterpolations == {LIGHT: [0.75, 0.25], BOLD: [0.25, 0.75]}
    assert font.instances[1].instanceInterpolations == {LIGHT: 0.75, BOLD: 0.25}


def check_output(folder, fmt, only=None):
    # The scalar factors and the automatic control were compared with Glyphs 3.
    expected = {"Control": (600, 120, 400, 600, 740, 560),
                "Manual": (550, 110, 350, 500, 720, 520),
                "Split": (550, 110, 350, 700, 760, 520)}
    if only:
        expected = {only: expected[only]}
    files = {p.stem.split("-")[-1]: p for p in folder.glob("*." + fmt)}
    assert set(files) == set(expected), files
    for style, path in files.items():
        width, left, right, top, cap, advance = expected[style]
        with TTFont(path) as font:
            layer = font.getGlyphSet()
            pen = BoundsPen(layer)
            layer["A"].draw(pen)
            assert pen.bounds == (left, 0, right, top), (path, pen.bounds)
            assert font["hmtx"]["A"] == (width, left), (path, font["hmtx"]["A"])
            assert font["OS/2"].sCapHeight == cap, (path, font["OS/2"].sCapHeight)
        if which("hb-shape"):
            glyphs = json.loads(subprocess.check_output(["hb-shape", "--output-format=json", path, "AB"]))
            assert glyphs[0]["ax"] == advance, (path, glyphs)


def editable(cli, sources, folder, backends):
    for index, name in enumerate(("Control", "Manual", "Split", "Disabled")):
        destination = folder / (name + (".glyphspackage" if index % 2 else ".glyphs"))
        source = sources[(0, 1, 0, 2)[index]]
        subprocess.run([cli, source, "--save", destination, "--instance-index", str(index)],
                       check=True, stdout=subprocess.DEVNULL)
        copy = folder / f"Reopened-{index}.glyphs"
        subprocess.run([cli, destination, "--save", copy], check=True, stdout=subprocess.DEVNULL)
        data = openstep_plist.loads(copy.read_text(), use_numbers=True)
        master, = data["fontMaster"]
        style, = data["instances"]
        assert style["name"] == master["name"] == name and style.get("exports", 1) == 1
        assert not style.keys() & {"manualInterpolation", "instanceInterpolations"}
        assert data["userData"] == DATA
        assert all(len(g["layers"]) == 1 and g["layers"][0]["layerId"] == master["id"] for g in data["glyphs"])
        resolved = GSFont(copy)
        assert resolved.glyphs["A"].layers[0].width == [600, 550, 550, 475][index]
        if name == "Disabled":
            assert style["userData"] == DATA
            assert style["customParameters"][0]["disabled"] == 1
        if name != "Split":
            continue
        assert data["kerningLTR"][master["id"]]["A"]["B"] == -30
        assert resolved.masters[0].capHeight == 760
        for backend in backends:
            for fmt in ("ttf", "otf"):
                out = folder / f"single-{backend}-{fmt}"
                out.mkdir()
                subprocess.run([cli, destination, "--out", out, "--format", fmt, "--backend", backend,
                                "--python", sys.executable], check=True, stdout=subprocess.DEVNULL)
                check_output(out, fmt, only="Split")
    for target, invalid in [(sources[0], "2"), (sources[2] / "Sub.glyphs", "1"), (folder / "Out.ufo", "2"),
                            (folder / "Bad.glyphs", "100"), (folder / "Bad.glyphs", "-1")]:
        result = subprocess.run([cli, sources[2] if target.parent == sources[2] else sources[0],
                                 "--save", target, "--instance-index", invalid], capture_output=True)
        assert result.returncode > 0 and (target == sources[0] or not target.exists()), (target, result)
    print("Editable sources verified for automatic, manual, X/Y and inactive instances")


def check(cli, folder):
    legacy = folder / "Source.glyphs"
    legacy.write_text(openstep_plist.dumps(original()))
    digest = sha256(legacy.read_bytes()).digest()
    sources = [legacy]
    for ext in ["glyphs", "glyphspackage"]:
        copy = folder / ("Converted." + ext)
        subprocess.run([cli, legacy, "--save", copy], check=True, stdout=subprocess.DEVNULL)
        check_source(copy)
        sources.append(copy)
    again = folder / "Reopened.glyphs"
    subprocess.run([cli, sources[-1], "--save", again], check=True, stdout=subprocess.DEVNULL)
    check_source(again)
    backends = ["native", "fontmake"] if find_spec("fontmake") else ["native"]
    editable(cli, sources, folder, backends)
    for i, source in enumerate(sources):
        for backend in backends:
            for fmt in ["ttf", "otf"]:
                dest = folder / f"out-{i}-{backend}-{fmt}"
                dest.mkdir()
                subprocess.run([cli, source, "--out", dest, "--format", fmt, "--backend", backend,
                                "--python", sys.executable], check=True, stdout=subprocess.DEVNULL)
                check_output(dest, fmt)
    assert sha256(legacy.read_bytes()).digest() == digest
    print(f"Legacy flags, user data and manual factors verified in {18 * len(backends)} static fonts")


if __name__ == "__main__":
    with TemporaryDirectory() as directory:
        check(Path(sys.argv[1]).resolve(), Path(directory))
