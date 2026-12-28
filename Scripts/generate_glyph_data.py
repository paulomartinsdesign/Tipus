#!/usr/bin/env python3
"""Regenerate Sources/TipusCore/GlyphDataTables.swift.

Usage:
  curl -O https://www.unicode.org/Public/18.0.0/ucd/UnicodeData.txt
  curl -O https://www.unicode.org/Public/18.0.0/ucd/Scripts.txt
  .venv/bin/python Scripts/generate_glyph_data.py UCD_DIR > Sources/TipusCore/GlyphDataTables.swift

Inputs: the Unicode Character Database (Unicode License v3) and the Adobe Glyph
List For New Fonts shipped with fontTools (BSD 3-Clause).
"""
import sys

from fontTools import agl

COMBINING = {
    0x0300: "gravecomb", 0x0301: "acutecomb", 0x0302: "circumflexcomb", 0x0303: "tildecomb",
    0x0304: "macroncomb", 0x0306: "brevecomb", 0x0307: "dotaccentcomb", 0x0308: "dieresiscomb",
    0x0309: "hookabovecomb", 0x030A: "ringcomb", 0x030B: "hungarumlautcomb", 0x030C: "caroncomb",
    0x030F: "dblgravecomb", 0x0311: "breveinvertedcomb", 0x0312: "commaturnedabovecomb",
    0x031B: "horncomb", 0x0323: "dotbelowcomb", 0x0324: "dieresisbelowcomb", 0x0325: "ringbelowcomb",
    0x0326: "commaaccentcomb", 0x0327: "cedillacomb", 0x0328: "ogonekcomb",
    0x032D: "circumflexbelowcomb", 0x032E: "brevebelowcomb", 0x0330: "tildebelowcomb",
    0x0331: "macronbelowcomb", 0x0335: "strokeshortcomb", 0x0338: "slashlongcomb",
}


def main(ucd):
    gc, decomp, first = {}, {}, None
    for line in open(f"{ucd}/UnicodeData.txt", encoding="utf-8"):
        f = line.rstrip("\n").split(";")
        cp, name, cat = int(f[0], 16), f[1], f[2]
        if name.endswith(", First>"):
            first = cp
            continue
        if name.endswith(", Last>"):
            for c in range(first, cp + 1):
                gc[c] = cat
            continue
        gc[cp] = cat
        if f[5] and not f[5].startswith("<"):
            decomp[cp] = [int(x, 16) for x in f[5].split()]
    script = {}
    for line in open(f"{ucd}/Scripts.txt", encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line:
            continue
        rng, sc = [x.strip() for x in line.split(";")]
        a, b = (rng.split("..") + [rng])[:2]
        for c in range(int(a, 16), int(b, 16) + 1):
            script[c] = sc
    ranges = []
    for cp in sorted(gc):
        key = (gc[cp], script.get(cp, "Unknown"))
        if ranges and ranges[-1][1] == cp - 1 and ranges[-1][2] == key:
            ranges[-1][1] = cp
        else:
            ranges.append([cp, cp, key])
    names = dict(agl.UV2AGL)
    names.update(COMBINING)

    print("""// Glyph data tables generated from the Unicode Character Database
// (UnicodeData.txt, Scripts.txt; Unicode License v3, see LICENSES/Unicode-License-v3.txt)
// and the Adobe Glyph List For New Fonts (BSD 3-Clause, see
// LICENSES/AGLFN-BSD-3-Clause.txt), plus Tipus's own names for combining
// marks ("…comb"). Regenerate with Scripts/generate_glyph_data.py.

enum GlyphDataTables {""")
    print('    /// "first last generalCategory script", hex code points, assigned characters only.')
    print('    static let ranges = """')
    for a, b, (c, s) in ranges:
        print(f"{a:X} {b:X} {c} {s}")
    print('"""')
    print()
    print('    /// "codepoint name": nice glyph names.')
    print('    static let names = """')
    for cp in sorted(names):
        print(f"{cp:04X} {names[cp]}")
    print('"""')
    print()
    print('    /// "codepoint part part…": canonical decompositions (one level).')
    print('    static let decompositions = """')
    for cp in sorted(decomp):
        print(f"{cp:04X} " + " ".join(f"{x:04X}" for x in decomp[cp]))
    print('"""')
    print("}")


if __name__ == "__main__":
    main(sys.argv[1])
