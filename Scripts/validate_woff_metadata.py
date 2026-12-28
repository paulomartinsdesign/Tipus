"""Exercise UFO → .glyphs → WOFF/WOFF2 with different metadata on two masters.

From the project root, run .venv/bin/python Scripts/validate_woff_metadata.py
after swift build -c release. The test uses a temporary directory.
"""
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
from xml.etree import ElementTree as ET

from fontTools.designspaceLib import DesignSpaceDocument
from fontTools.ttLib import TTFont
import ufoLib2


def write_source(folder, style, location, design):
    font = ufoLib2.Font()
    font.info.familyName = "Web Test"
    font.info.styleName = style
    font.info.unitsPerEm = 1000
    font.info.ascender = 800
    font.info.descender = -200
    glyph = font.newGlyph("A")
    glyph.unicode = 65
    glyph.width = 600 + location
    pen = glyph.getPen()
    pen.moveTo((20, 0))
    pen.lineTo((100, 600))
    pen.lineTo((200, 0))
    pen.closePath()
    path = folder / (style + ".ufo")
    font.save(path)
    info_file = path / "fontinfo.plist"
    info = plistlib.loads(info_file.read_bytes())
    info["woffMetadataUniqueID"] = {"id": style}
    info["woffMetadataLicense"] = {"text": [{"language": "pt-BR", "text": "Edição & uso"}]}
    info_file.write_bytes(plistlib.dumps(info))
    design.addSourceDescriptor(name=style, path=str(path), familyName="Web Test",
                               styleName=style, location={"Weight": location})


def verify(folder):
    cli = Path(".build/release/TipusExport").resolve()
    design = DesignSpaceDocument()
    design.addAxisDescriptor(name="Weight", tag="wght", minimum=400, default=400, maximum=700)
    # Source order differs from alphabetical order in the exported filenames.
    write_source(folder, "Regular", 400, design)
    write_source(folder, "Bold", 700, design)
    project = folder / "WebTest.designspace"
    design.write(project)
    saved = folder / "WebTest.glyphs"
    subprocess.run([cli, project, "--save", saved], check=True)
    for backend in ("native", "fontmake"):
        destination = folder / backend
        subprocess.run([cli, saved, "--out", destination, "--backend", backend, "--format", "ttf",
                        "--python", sys.executable, "--flavors", "plain,woff,woff2"], check=True)
        for style in ("Regular", "Bold"):
            stem = destination / ("WebTest-" + style)
            with TTFont(stem.with_suffix(".ttf")) as sfnt:
                for extension in (".woff", ".woff2"):
                    with TTFont(stem.with_suffix(extension), checkChecksums=2) as web:
                        xml = ET.fromstring(web.flavorData.metaData)
                        assert xml.find("uniqueid").get("id") == style
                        text = xml.find("license/text")
                        assert text.get("{http://www.w3.org/XML/1998/namespace}lang") == "pt-BR"
                        assert text.text == "Edição & uso"
                        assert web.getBestCmap() == sfnt.getBestCmap()
                        assert web["hmtx"].metrics == sfnt["hmtx"].metrics
                        if extension == ".woff":
                            assert set(web.reader.keys()) == set(sfnt.reader.keys())
                            assert all(web.reader[tag] == sfnt.reader[tag] for tag in sfnt.reader.keys())
            print(f"{backend} {style}: WOFF and WOFF2 verified")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        verify(Path(work))
