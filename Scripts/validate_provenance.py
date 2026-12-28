"""Recheck the locally pinned inputs to Tipus's attribution inventory."""
from importlib.metadata import distribution, version
from pathlib import Path
import argparse
import hashlib
import json
import re
import subprocess
import sys

import glyphsLib
from glyphsLib.builder.constants import LANGUAGE_MAPPING
from fontTools.cffLib import cffStandardStrings
from fontTools.ttLib.standardGlyphOrder import standardGlyphOrder
from fontTools.ttLib.tables.O_S_2f_2 import OS2_UNICODE_RANGES

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--ucd", type=Path, help="Unicode 18.0.0 folder containing Scripts.txt and UnicodeData.txt")
args = parser.parse_args()

root = Path(__file__).resolve().parents[1]
core = root / "Sources/TipusCore"
lib = Path(glyphsLib.__file__).parent


def check(result, message):
    if not result:
        raise SystemExit("FAIL " + message)
    print("pass", message)


for name, release, notice in (("glyphsLib", "6.16.2", "Apache-2.0"), ("fontTools", "4.67.0", "fontTools-MIT")):
    check(version(name) == release, f"{name} {release}")
    dist = distribution(name)
    upstream = next(p for p in dist.files if str(p).endswith("licenses/LICENSE"))
    actual = (root / "LICENSES" / (notice + ".txt")).read_text()
    check(actual.split() == dist.locate_file(upstream).read_text().split(), notice)

check((root / "LICENSES/GlyphData-MIT.txt").read_text().strip() ==
      (lib / "data/GlyphData_LICENSE").read_text().strip(), "GlyphData MIT")
# Notices not covered by the two installed package metadata checks above.
for name, digest in {
    "FontForge-BSD-3-Clause.txt": "68f0c9f78602ab2db65b38751a62f96d7bf83edebb1046ef55ce616250e17b6e",
    "AGLFN-BSD-3-Clause.txt": "3c9036921fd586bd46482bbae23b1406c025df794a646d35d4c54ae83554c4a9",
    "Unicode-License-v3.txt": "e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96",
}.items():
    check(hashlib.sha256((root / "LICENSES" / name).read_bytes()).hexdigest() == digest, name)
inventory = (root / "THIRD_PARTY.md").read_text()
for notice in sorted((root / "LICENSES").glob("*.txt")):
    check(notice.relative_to(root).as_posix() in inventory, "attribution " + notice.name)
for path in ("filters/eraseOpenCorners.py", "filters/cornerComponents.py"):
    check("copyright" not in (lib / path).read_text().lower(), path + " project notice only")
for path, year in (("builder/constants.py", 2015), ("builder/color_layers.py", 2021)):
    check(f"Copyright {year} Google Inc." in (lib / path).read_text(), path + " notice")

text = (core / "ExportParameters.swift").read_text().split("static let languageIDs:", 1)[1].split("= [", 1)[1].split("]", 1)[0]
pairs = re.findall(r'"([^"]+)":\s*(0x[0-9A-F]+)', text)
check(len(pairs) == 85 and {tag: int(number, 16) for tag, number in pairs} ==
      {key: value for key, value in LANGUAGE_MAPPING.items() if value is not None}, "85 language IDs")
strings = (core / "CFFStandardStrings.swift").read_text().split("static let all:", 1)[1]
check(re.findall(r'"([^"]+)"', strings) == list(cffStandardStrings), "391 CFF standard names in order")
subprocess.run([sys.executable, "-B", root / "Scripts/generate_starters.py", "--check"], check=True, cwd=root)
# Check both the contents and the set of files in upstream fixture directories.
fixtures = json.loads((root / "Fixtures/SOURCES.json").read_text())
expected = {p.relative_to(root).as_posix() for name in ("glyphsLib", "SixCaps", "Quantico")
            for p in (root / "Fixtures" / name).rglob("*") if p.is_file() and p.name != ".DS_Store"}
check(set(fixtures) == expected, "complete upstream test inventory")
pinned = {"glyphsLib": ("glyphsLib", "edf5ce51", "tests/data/"),
          "SixCaps": ("sixcaps", "de9fac49", "sources/"),
          "Quantico": ("quantico", "1a0cb108", "sources/")}
for path, reference in fixtures.items():
    local = Path(path)
    repo, commit, directory = pinned[local.parts[1]]
    source = (directory if local.suffix == ".glyphs" else "") + local.name
    check(reference["source"] == f"https://raw.githubusercontent.com/googlefonts/{repo}/{commit}/{source}",
          "source " + path)
    check(hashlib.sha256((root / path).read_bytes()).hexdigest() == reference["sha256"], path)

data = (core / "OpenTypeData.swift").read_text()
ranges = [(int(a, 16), int(b, 16), int(n)) for a, b, n in
          re.findall(r"\(0x([0-9A-F]+), 0x([0-9A-F]+), (\d+)\)", data)]
expected_ranges = sorted((a, b, bit) for bit, blocks in enumerate(OS2_UNICODE_RANGES) for _, (a, b) in blocks)
check(ranges == expected_ranges, f"{len(ranges)} OpenType Unicode intervals")
names = re.findall(r'"([^"]+)"', data.split("static let standardMacGlyphNames:", 1)[1])
check(names == list(standardGlyphOrder), "258 Macintosh glyph names in order")

if args.ucd:
    for name, digest in {
        "UnicodeData.txt": "0736451de439ae7baf1425136617da495e09ee5afbe6e394374db7009ea08950",
        "Scripts.txt": "0071fd81b6aeae25f6e8bce8efec3066a6476a91b49bdb2f52dc76e817862a6a",
    }.items():
        check(hashlib.sha256((args.ucd / name).read_bytes()).hexdigest() == digest, name)
    regenerated = subprocess.check_output([sys.executable, "-B", root / "Scripts/generate_glyph_data.py",
                                           args.ucd.resolve()], cwd=root)
    check(regenerated == (core / "GlyphDataTables.swift").read_bytes(), "regenerated Unicode/AGLFN tables")

for path in [*root.glob("*.md"), *(root / "docs").rglob("*.md"), root / "Fixtures/README.md"]:
    local = [url for url in re.findall(r"\]\(([^()]+)\)", path.read_text()) if "://" not in url]
    for url in local:
        target, _, anchor = url.partition("#")
        destination = (path.parent / target).resolve() if target else path
        if not (destination.is_relative_to(root) and destination.exists()):
            raise SystemExit(f"FAIL missing or external link in {path.name}: {url}")
        if anchor and destination.suffix == ".md":
            headings = re.findall(r"^#{1,6} +(.+)$", destination.read_text(), re.M)
            ids = {re.sub(r"[^\w -]", "", h.strip().lower()).replace(" ", "-") for h in headings}
            if anchor not in ids:
                raise SystemExit(f"FAIL missing section in {path.name}: {url}")
    print(f"pass {len(local)} links in {path.relative_to(root)}")
