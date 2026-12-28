"""Check the names clients see in GSUB after legacy conversion and OpenType export."""
from hashlib import sha256
from importlib.util import find_spec
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.ttLib import TTFont
from glyphsLib import GSClass, GSFeature, GSFeaturePrefix, GSFont, to_ufos


def stylistic_names(binary):
    names = binary["name"].names
    return {
        entry.FeatureTag: {
            (record.platformID, record.platEncID, record.langID): record.toUnicode()
            for record in names if record.nameID == entry.Feature.FeatureParams.UINameID
        }
        for entry in binary["GSUB"].table.FeatureList.FeatureRecord
        if entry.FeatureTag.startswith("ss")
    }


def make_source(fixture, path):
    font = GSFont(str(fixture))
    font.instances = [next(instance for instance in font.instances if instance.name == "Regular")]
    font.kerning = {}
    font.features = []
    for tag, code, notes in [
        ("ss01", "sub A by I;", 'Name: Ensaio "1"\\A\nRevisão.'),
        ("ss02", "sub I by A;", 'featureNames { name "Wide"; name 3 1 0x416 "Largo"; };'),
        ("ss03", "sub A by I;", 'featureNames { name 1 0 0 "Mac"; name "Windows"; };'),
    ]:
        feature = GSFeature(tag, code)
        feature.notes = notes
        font.features.append(feature)
    group = GSClass("Initials", "A I")
    group.notes = "Notas da classe"
    font.classes = [group]
    prefix = GSFeaturePrefix("Scripts", "languagesystem DFLT dflt;")
    prefix.notes = "Notas do prefixo"
    font.featurePrefixes = [prefix]
    font.save(str(path))
    return GSFont(str(path))


def check(cli, fixture, directory):
    def run(*args):
        subprocess.run([cli, *args], check=True, stdout=subprocess.DEVNULL)

    source = directory / "Original.glyphs"
    original = make_source(fixture, source)
    digest = sha256(source.read_bytes()).digest()
    expected = {
        "ss01": {(3, 1, 1033): 'Ensaio "1"\\A'},
        "ss02": {(3, 1, 1033): "Wide", (3, 1, 1046): "Largo"},
        "ss03": {(3, 1, 1033): "Windows", (1, 0, 0): "Mac"},
    }
    base = directory / "Base.ttf"
    run(source, base)
    with TTFont(base) as binary:
        addOpenTypeFeaturesFromString(binary, to_ufos(original)[0].features.text)
        assert stylistic_names(binary) == expected, "independent Glyphs 2 compilation"

    backends = ["native", "fontmake"] if find_spec("fontmake") else ["native"]
    for document in [source, directory / "Copy.glyphs", directory / "Copy.glyphspackage"]:
        if document != source:
            run(source, "--save", document)
            saved = GSFont(str(document))
            for key in ["features", "classes", "featurePrefixes"]:
                assert [i.notes for i in getattr(original, key)] == [i.notes for i in getattr(saved, key)]
            assert saved.features[1].labels[1] == {"language": "PTG-BR", "value": "Largo"}
        for fmt in ["ttf", "otf"]:
            for backend in backends:
                target = directory / f"{document.name}-{fmt}-{backend}"
                target.mkdir()
                run(document, "--out", target, "--format", fmt, "--backend", backend, "--python", sys.executable)
                binary_path, = target.glob("*." + fmt)
                with TTFont(binary_path) as binary:
                    assert stylistic_names(binary) == expected, (document.name, fmt, backend)
    assert sha256(source.read_bytes()).digest() == digest
    print(f"Stylistic sets: notes and GSUB names verified in {6 * len(backends)} exports ({', '.join(backends)})")


if __name__ == "__main__":
    with TemporaryDirectory() as tmp:
        check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(tmp))
