"""Check static TrueType instruction programs, including actual grid fitting when FreeType is available."""
from copy import deepcopy
from pathlib import Path
from shutil import which
from tempfile import TemporaryDirectory
import math
import shlex
import subprocess
import sys

from fontTools.ttLib import TTFont
import openstep_plist

ROOT = Path(__file__).resolve().parents[1]
CLI = Path(sys.argv[1]).resolve()
PRISMA = ROOT / "docs/verificacoes/Prisma.glyphs"


def export(source, name, *flags, fmt="ttf", expected="native"):
    out = root / name
    cmd = [CLI, source, "--out", out, "--format", fmt, "--python", sys.executable, *flags]
    run = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
    log = run.stdout + run.stderr
    assert run.returncode == 0 and "backend: " + expected in log, log
    [file] = out.glob("*." + fmt)
    return file, log


def source(doc, name):
    path = root / (name + ".glyphs")
    path.write_text(openstep_plist.dumps(doc))
    return path


def proof():
    doc = openstep_plist.loads(PRISMA.read_text(), use_numbers=True)
    h = doc["glyphs"][1]
    doc.update(glyphs=[h], familyName="Grid QA", instances=[dict(name="Proof", axesValues=[])])
    layer = h["layers"][0]
    for node in layer["shapes"][0]["nodes"]:
        node[1] += 37  # avoid a snap point already aligned with the baseline
    layer["hints"][1]["options"] = 0
    layer["hints"][4]["options"] = 1
    return doc


def compile_probe():
    config = which("freetype-config")
    pkg = which("pkg-config")
    if not which("clang") or not (config or pkg):
        return None
    cmd = [config, "--cflags", "--libs"] if config else [pkg, "--cflags", "--libs", "freetype2"]
    flags = subprocess.run(cmd, text=True, capture_output=True)
    if flags.returncode:
        return None
    binary = root / "points"
    subprocess.run(["clang", "-Wall", "-Werror", str(ROOT / "Scripts/check_tt_points.c"),
                    *shlex.split(flags.stdout), "-o", binary], check=True)
    return binary


def fitted(probe, file, sizes):
    output = subprocess.check_output([probe, file, "72", *map(str, sizes)], text=True)
    result = {}
    for line in output.splitlines():
        size, hinted, *points = line.split()
        result[int(size), int(hinted)] = [tuple(map(int, pair.split(","))) for pair in points]
    return result


def inspect(file):
    with TTFont(file) as font:
        glyph = font["glyf"]["H"]
        points = list(glyph.coordinates)
        program = glyph.program
        assert font["maxp"].maxStackElements == 1
        assert font["maxp"].maxSizeOfInstructions == len(program.getBytecode()) > 0
        assert font["head"].flags & 8 and not font["head"].flags & 16
        assembly = [op.split("/*")[0].strip() for op in program.getAssembly()]
        for instruction in ("SVTCA[0]", "MDAP[1]", "MDRP[01100]", "SHP[0]", "IP[ ]", "IUP[0]",
                            "SVTCA[1]", "RUTG[ ]", "IUP[1]"):
            assert instruction in assembly, (instruction, assembly)
        operands = [points[int(op)] for op in assembly if op.isdecimal()]
        assert operands == [(66, 37), (66, 37), (66, 737), (66, 737), (538, 737),
                            (66, 37), (66, 737), (216, 456), (538, 37)], operands
        return points, program.getBytecode()


def verify_rendering(probe, file, points):
    sizes = (7, 9, 11, 13, 15, 17, 24, 37, 65)
    values = fitted(probe, file, sizes)
    for size in sizes:
        before, after = values[size, 0], values[size, 1]
        bottom, top, shift, ip, snap = map(points.index, [(66, 37), (66, 737), (538, 737), (216, 456), (538, 37)])
        expected_base = ((before[bottom][1] + 32) // 64) * 64
        expected_top = expected_base + ((before[top][1] - before[bottom][1] + 32) // 64) * 64
        assert after[bottom][1] == expected_base and after[top][1] == expected_top, (size, before, after)
        assert after[shift][1] == expected_top, (size, after)
        expected_mid = expected_base + (expected_top - expected_base) * 419 / 700
        assert abs(after[ip][1] - expected_mid) <= 2, (size, after[ip], expected_mid)
        assert after[snap][0] == math.ceil(before[snap][0] / 64) * 64
        # IUP should shift the remaining X coordinates by the same amount.
        assert len({new[0] - old[0] for old, new in zip(before, after)}) == 1


def check():
    probe = compile_probe()
    path = source(proof(), "source")
    file, log = export(path, "auto", "--flavors", "plain,woff,woff2")
    assert "compiladas" not in log, log
    points, program = inspect(file)
    for ext in ("woff", "woff2"):
        assert inspect(file.with_suffix("." + ext)) == (points, program)
    kept, _ = export(path, "keep", "--backend", "native", "--overlaps", "keep")
    inspect(kept)
    print("  ok    native glyf, maxp, point references after overlap removal and TTF/WOFF/WOFF2 programs")
    if probe:
        verify_rendering(probe, file, points)
        verify_rendering(probe, kept, inspect(kept)[0])
        print("  ok    FreeType pedantic, autohint disabled, both axes and IUP at nine sizes with and without overlap removal")
    else:
        print("  skip  FreeType development headers unavailable")

    # Four rounding modes. An unrounded snap still marks the point touched.
    for mode, instruction in [(0, "RTG"), (1, "RUTG"), (2, "RDTG"), (4, "MDAP[0]")]:
        doc = proof()
        doc["glyphs"][0]["layers"][0]["hints"] = [dict(type="TTSnap", horizontal=1, origin=[0, 0], options=mode)]
        test, _ = export(source(doc, f"mode{mode}"), f"mode{mode}", "--backend", "native")
        with TTFont(test) as font:
            glyph = font["glyf"]["H"]
            assert any(op.startswith(instruction) for op in glyph.program.getAssembly())
            index = list(glyph.coordinates).index((66, 37))
        if probe:
            results = fitted(probe, test, [9, 15])
            for size in (9, 15):
                y = results[size, 0][index][1]
                expected = {0: ((y + 32) // 64) * 64, 1: math.ceil(y / 64) * 64, 2: y // 64 * 64, 4: y}
                assert results[size, 1][index][1] == expected[mode]
    print("  ok    Snap rounding to nearest, ceiling, floor and unrounded")

    # More than 255 contour points, reverse the outer direction on export.
    doc = proof()
    layer = doc["glyphs"][0]["layers"][0]
    layer["shapes"] = [dict(closed=1, nodes=[[x, 37, "l"], [x+4, 37, "l"], [x+4, 737, "l"], [x, 737, "l"]])
                       for x in range(10, 690, 10)]
    layer["hints"] = [dict(type="TTSnap", horizontal=1, origin=[67, 1])]
    large, _ = export(source(doc, "large"), "large", "--backend", "native", "--overlaps", "keep")
    with TTFont(large) as font:
        glyph = font["glyf"]["H"]
        assert 0xb8 in glyph.program.getBytecode()
        [number] = [int(x) for x in glyph.program.getAssembly() if x.isdigit()]
        assert number > 255 and glyph.coordinates[number] == (684, 37)
    if probe:
        fitted(probe, large, [9, 24])

    doc = proof()
    layer = doc["glyphs"][0]["layers"][0]
    layer["shapes"].append(deepcopy(layer["shapes"][0]))
    bad, log = export(source(doc, "overlap"), "overlap", "--overlaps", "keep")
    with TTFont(bad) as font:
        assert not font["glyf"]["H"].program.getBytecode()
        assert font["maxp"].maxSizeOfInstructions == font["maxp"].maxStackElements == 0
    assert "ambíguo" in log and "0/5" in log, log
    print("  ok    PUSHW and refusal to bind ambiguous points")
    otf, log = export(path, "cff", "--backend", "native", fmt="otf")
    with TTFont(otf) as font:
        assert "CFF " in font and "glyf" not in font and "TrueType manuais" not in log
    _, log = export(PRISMA, "fontmake", "--backend", "fontmake", expected="fontmake")
    assert "não compila" in log
    print("  ok    explicit fontmake and CFF behavior")


with TemporaryDirectory(prefix="tipus-tt-") as scratch:
    root = Path(scratch)
    check()
