"""Compare the Glyphs 2 reference font with both forms of its saved Glyphs 3 copy."""
from hashlib import sha256
from pathlib import Path
from math import isclose
import subprocess
import sys
from tempfile import TemporaryDirectory

import openstep_plist
from fontTools.pens.recordingPen import RecordingPointPen
from fontTools.ttLib import TTFont
from fontTools.ufoLib import UFOReader
from glyphsLib import GSFont


def annotations(font):
    return {
        (glyph.name, layer.layerId): [
            (a.type, a.text, tuple(a.position), a.angle, a.width) for a in layer.annotations
        ]
        for glyph in font.glyphs for layer in glyph.layers if layer.annotations
    }


def check_images(original, saved, source, destination):
    found = 0
    for glyph in original.glyphs:
        for layer in glyph.layers:
            old = layer.backgroundImage
            new = saved.glyphs[glyph.name].layers[layer.layerId].backgroundImage
            if old is None:
                assert new is None
                continue
            found += 1
            assert new is not None, (glyph.name, layer.layerId)
            assert (source.parent / old.path).resolve() == (destination.parent / new.path).resolve()
            assert tuple(old.crop) == tuple(new.crop) and old.alpha == new.alpha and old.locked == new.locked
            assert all(isclose(a, b, abs_tol=1e-6) for a, b in zip(old.transform, new.transform, strict=True))
    assert found, "reference fixture needs an image"


def check_otf(source_master, path):
    blue, other = [], []
    for zone in sorted(source_master.alignmentZones, key=lambda z: z.position):
        values = blue if zone.position == 0 or zone.size > 0 else other
        values.extend(sorted([zone.position, zone.position + zone.size]))
    h, v = list(source_master.horizontalStems), list(source_master.verticalStems)
    expected = {
        "BlueValues": blue, "OtherBlues": other,
        "BlueScale": 0.75 / max(abs(z.size) for z in source_master.alignmentZones),
        "StdHW": h[0], "StdVW": v[0], "StemSnapH": h, "StemSnapV": v,
    }
    with TTFont(path) as font:
        private = font["CFF "].cff.topDictIndex[0].Private
        for key, value in expected.items():
            actual = getattr(private, key, None)
            assert actual == value, (source_master.name, key, actual, value)


def check_design_fields(cli, fixture, directory):
    # Use the public v2 spellings, including fields glyphsLib's v2 writer omits.
    root = openstep_plist.loads(fixture.read_text(), use_numbers=True)
    masters = root["fontMaster"]
    mid = masters[0]["id"]
    masters[0].update(iconName="Light", visible=0, italicAngle=12)
    masters[1]["customParameters"].append({"name": "Master Name", "value": "Text Regular"})
    root["vertKerning"] = {mid: {"A": {"I": -73, "A": 0}, "@MMK_T_top": {"I": 14}}}
    glyph = next(g for g in root["glyphs"] if g["glyphname"] == "A")
    vertical_fields = {
        "bottomKerningGroup": ("kernBottom", "lower"), "topKerningGroup": ("kernTop", "upper"),
        "bottomMetricsKey": ("metricBottom", "=I"), "topMetricsKey": ("metricTop", "=I+3"),
        "vertWidthMetricsKey": ("metricVertWidth", "=I"),
    }
    for old, (_, value) in vertical_fields.items():
        glyph[old] = value
    root["customParameters"] = [p for p in root["customParameters"] if p["name"] != "Axes"]
    instance = root["instances"][0]
    instance.update(axesValues=[80, 88, -12, 7.5], interpolationWeight=10)
    root["instances"][1]["interpolationCustom1"] = -2
    masters[0]["widthValue"] = 75
    for explicit in (False, True):
        if explicit:
            names = ["Weight", "Width", "Optical", "Grade"]
            tags = ["wght", "wdth", "opsz", "GRAD"]
            root["customParameters"].extend([
                {"name": "Axes", "disabled": 1, "value": [{"Name": "Old", "Tag": "XXXX"}]},
                {"name": "Axes", "value": [
                    {"Name": n, "Tag": t, "Hidden": int(t == "GRAD")} for n, t in zip(names, tags)
                ]},
            ])
        source = directory / f"Design-{int(explicit)}.glyphs"
        source.write_text(openstep_plist.dumps(root))
        digest = sha256(source.read_bytes()).digest()
        for ext in ("glyphs", "glyphspackage"):
            dest = directory / f"DesignCopy-{int(explicit)}.{ext}"
            subprocess.run([cli, source, "--save", dest], check=True, capture_output=True)
            font = GSFont(str(dest))
            assert list(font.instances[0].axes) == [80, 88, -12, 7.5]
            assert font.instances[1].axes[3] == -2 and font.masters[0].axes[1] == 75
            assert font.masters[0].name == "Light Italic" and font.masters[1].name == "Text Regular"
            assert font.masters[0].iconName == "Light" and font.kerningVertical == root["vertKerning"]
            assert len(font.axes) == 4, (explicit, ext, [(a.name, a.axisTag) for a in font.axes])
            if explicit:
                assert [a.axisTag for a in font.axes] == tags and font.axes[3].hidden
            info_file = dest if ext == "glyphs" else dest / "fontinfo.plist"
            info = openstep_plist.loads(info_file.read_text(), use_numbers=True)
            assert info["fontMaster"][0]["visible"] == 0 and "vertKerning" not in info
            if explicit:
                saved_axes = [p for p in info["customParameters"] if p["name"] == "Axes"]
                assert not saved_axes
                assert info["userData"]["com.myglyphs.legacy.disabledParameters"] == [root["customParameters"][-2]]
            if ext == "glyphspackage":
                records = (openstep_plist.loads(p.read_text()) for p in (dest / "glyphs").glob("*.glyph"))
            else:
                records = info["glyphs"]
            saved_glyph = next(g for g in records if g["glyphname"] == "A")
            for old, (new, expected) in vertical_fields.items():
                assert old not in saved_glyph and saved_glyph[new] == expected
        assert sha256(source.read_bytes()).digest() == digest
    print("Design data: master metadata, four axis locations and vertical kerning verified in four copies")


def check_extensions(cli, source, folder):
    """Unknown v2 fields survive in userData without becoming live v3 properties."""
    root = openstep_plist.loads(source.read_text(), use_numbers=True)
    fields = "com.myglyphs.legacy.fields"
    children = "com.myglyphs.legacy.children"
    key = "org.example.test"
    payload = {"label": "007", "nested": [1, "1", -0.125, {"accent": "Á"}]}
    root.setdefault("userData", {}).update({fields: "original", children: "original"})
    root["classes"] = [dict(name="Test", code="A", **{key: "class"})]
    root["features"] = [dict(name="liga", code="", **{key: "feature"})]
    root["featurePrefixes"] = [dict(name="Test", code="", **{key: "prefix"})]
    gid = next(g for g in root["glyphs"] if g["glyphname"] == "A")
    layer = gid["layers"][0]
    layer["anchors"] = [dict(name="top", position="{100, 700}")]
    layer["components"] = [dict(name="B", alignment=-1)]
    layer["paths"][0].update({key: payload, "locked": "1"})
    for item in (root, root["fontMaster"][0], root["instances"][0], gid, layer,
                 layer["anchors"][0], layer["components"][0]):
        item[key] = payload
    legacy = folder / "Extension.glyphs"
    legacy.write_text(openstep_plist.dumps(root))
    original = legacy.read_bytes()
    for ext in ("glyphs", "glyphspackage"):
        copy = folder / f"Extended.{ext}"
        again = folder / f"Reopened-{ext}.glyphs"
        subprocess.run([cli, legacy, "--save", copy], check=True, capture_output=True)
        subprocess.run([cli, copy, "--save", again], check=True, capture_output=True)
        result = openstep_plist.loads(again.read_text(), use_numbers=True)
        data = result["userData"]
        assert data[fields] == data[children] == "original"
        assert data[fields + ".1"][key] == payload and key not in result
        assert {e["kind"]: e["fields"][key] for e in data[children + ".1"]} == {
            "features": "feature", "classes": "class", "featurePrefixes": "prefix"}
        glyph = next(g for g in result["glyphs"] if g["glyphname"] == "A")
        saved = glyph["layers"][0]
        for item in (result["fontMaster"][0], result["instances"][0], glyph, saved,
                     saved["anchors"][0], saved["shapes"][-1]):
            assert key not in item and item["userData"][fields][key] == payload, item
        assert saved["shapes"][0]["locked"] == 1 and key not in saved["shapes"][0]
        assert saved["userData"][children] == [{"kind": "path", "name": "0", "fields": {key: payload}}]
    assert legacy.read_bytes() == original
    print("Extension data, type preservation and collision handling verified in two copies")


def check_projected_components(cli, folder):
    """Read the projected nodes independently, then check the recovered link in a UFO."""
    source = folder / "Projection.glyphs"
    master = "11111111-1111-1111-1111-111111111111"
    base = [(10, 20), (10, 60), (50, 60), (50, 20)]
    matrices = {"B": (1, 0, 2, 0, 25, 75), "C": (0, -2, 0, 1, 100, 30)}
    glyphs = [dict(glyphname="A", layers=[dict(layerId=master, width=500, paths=[
        dict(closed=1, nodes=[f"{x} {y} LINE" for x, y in base])])])]
    for name, matrix in matrices.items():
        component = dict(name="A", alignment=-1, transform="{" + ",".join(map(str, matrix)) + "}")
        glyphs.append(dict(glyphname=name, layers=[dict(layerId=master, width=500, components=[component])]))
    source.write_text(openstep_plist.dumps(dict(familyName="Projection", unitsPerEm=1000,
                                                fontMaster=[dict(id=master, weight="Regular")], glyphs=glyphs)))
    original = source.read_bytes()
    for ext in ("glyphs", "glyphspackage"):
        copy = folder / f"Projected.{ext}"
        ufo = folder / f"Back-{ext}.ufo"
        subprocess.run([cli, source, "--save", copy], check=True, capture_output=True)
        independent = GSFont(str(copy))
        subprocess.run([cli, copy, "--save", ufo], check=True, capture_output=True)
        with UFOReader(ufo) as reader:
            glyph_set = reader.getGlyphSet()
            for name, matrix in matrices.items():
                a, b, c, d, dx, dy = matrix
                layer = independent.glyphs[name].layers[master]
                expected = [(a*x + c*y + dx, b*x + d*y + dy) for x, y in base]
                assert len(layer.components) == 0 and len(layer.paths) == 1
                assert [tuple(n.position) for n in layer.paths[0].nodes] == expected
                pen = RecordingPointPen()
                glyph_set[name].drawPoints(pen)
                assert len(pen.value) == 1 and pen.value[0][:2] == ("addComponent", ("A", matrix)), pen.value
    assert source.read_bytes() == original
    print("Projected nodes in glyphsLib and four recovered UFO component links verified")


def check_parameter_records(cli, source, folder):
    """Nested legacy options must survive converted parameters and repeated names."""
    doc = openstep_plist.loads(source.read_text(), use_numbers=True)
    archive = "com.myglyphs.legacy.parameterRecords"
    converted = "com.myglyphs.legacy.convertedParameters"
    knob = "org.example.options"
    data = {"accent": "Ê", "codes": [1, "1", "007", {"ratio": -0.125}]}

    def owners(root):
        return [root, root["fontMaster"][0], root["instances"][0]]

    for i, item in enumerate(owners(doc)):
        item.setdefault("userData", {}).update({archive: "user", converted: "user"})
        item["customParameters"] = [
            dict(name="Repeat", value={"id": i, **data}, **{knob: data}),
            dict(name="Repeat", value="002", disabled="1", **{knob: "off"})]
    doc["customParameters"].append(dict(name="Axes", value=[
        {"Name": "Weight", "Tag": "wght", knob: data}, {"Name": "Width", "Tag": "wdth"}]))
    owners(doc)[1]["customParameters"].append(dict(name="Master Name", value="Thin", **{knob: data}))
    owners(doc)[2]["customParameters"].append(dict(name="Axis Location", value=[
        {"Axis": "Weight", "Location": 320, knob: data}], **{knob: "mapped"}))
    original = folder / "Parameters.glyphs"
    original.write_text(openstep_plist.dumps(doc))
    before = original.read_bytes()
    for ext in ["glyphs", "glyphspackage"]:
        saved = folder / f"Parameters-v3.{ext}"
        again = folder / f"Parameters-{ext}-again.glyphs"
        for a, b in ((original, saved), (saved, again)):
            subprocess.run([cli, a, "--save", b], capture_output=True, check=True)
        result = openstep_plist.loads(again.read_text(), use_numbers=True)
        assert result["fontMaster"][0]["name"] == "Thin" and result["axes"][0]["tag"] == "wght"
        for i, (old, new) in enumerate(zip(owners(doc), owners(result))):
            custom = old["customParameters"]
            user = new["userData"]
            assert user[archive] == user[converted] == "user"
            assert archive + ".2" not in user and converted + ".2" not in user
            if i != 2:
                assert user[converted + ".1"] == [custom[-1]]
                custom = custom[:-1]
            assert user[archive + ".1"] == [dict(index=j, record=row) for j, row in enumerate(custom)]
            assert new["customParameters"][1]["disabled"] == 1
            assert all(knob not in row for row in new["customParameters"])
            assert [row["value"] for row in new["customParameters"]] == [row["value"] for row in custom]
        assert original.read_bytes() == before
    print("Nested parameter options, duplicate names and reserved user data verified in file and package")


def main(cli, source):
    original = GSFont(str(source))
    digest = sha256(source.read_bytes()).digest()
    with TemporaryDirectory() as tmp:
        folder = Path(tmp)
        check_design_fields(cli, source, folder)
        check_extensions(cli, source, folder)
        check_parameter_records(cli, source, folder)
        check_projected_components(cli, folder)
        for ext in ("glyphs", "glyphspackage"):
            copy = folder / f"Copy.{ext}"
            subprocess.run([cli, source, "--save", copy], check=True, capture_output=True)
            # Read the package through the app, then inspect its data with glyphsLib.
            readable = copy
            if ext == "glyphspackage":
                readable = folder / "FromPackage.glyphs"
                subprocess.run([cli, copy, "--save", readable], check=True, capture_output=True)
            saved = GSFont(str(readable))
            check_images(original, saved, source, readable)
            assert annotations(original) == annotations(saved), f"{ext}: layer annotations"
            for master in original.masters:
                otf = folder / f"{master.id}.otf"
                subprocess.run([cli, copy, otf, master.id], check=True, capture_output=True)
                check_otf(master, otf)
            print(f"{ext}: image links, annotations and CFF hinting for {len(original.masters)} masters verified")
    assert sha256(source.read_bytes()).digest() == digest, "legacy source changed"


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
