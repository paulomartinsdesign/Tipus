"""Compare the native editor's glyph origins to the exported OpenType fonts."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from fontTools.ttLib import TTFont


def positions(binary, text):
    output = subprocess.check_output(["hb-shape", "--output-format=json", binary, text])
    pen = 0
    result = []
    for entry in json.loads(output):
        result.append([pen + entry["dx"], entry["dy"]])
        pen += entry["ax"]
    return result


def check(exporter, source, directory, fmt):
    folder = directory / fmt
    subprocess.run([exporter, source, "--out", folder, "--format", fmt, "--backend", "native",
                    "--python", sys.executable], check=True)
    binary, = folder.glob("*." + fmt)
    with TTFont(binary) as font:
        gpos = font["GPOS"].table
        assert {"hebr", "arab"} <= {entry.ScriptTag for entry in gpos.ScriptList.ScriptRecord}
        assert {"curs", "kern", "mark", "mkmk"} <= {entry.FeatureTag for entry in gpos.FeatureList.FeatureRecord}
        assert {2, 3, 4, 6} <= {entry.LookupType for entry in gpos.LookupList.Lookup}
    print("pass", fmt, "GPOS scripts and attachment lookups")
    if not shutil.which("hb-shape"):
        print("skip", fmt, "HarfBuzz not installed")
        return
    samples = json.loads(Path(str(source) + ".json").read_text())
    assert len(samples) == 5
    for text, expected in samples.items():
        result = positions(binary, text)
        assert result == expected, (fmt, text, result, expected)
    print("pass", fmt, "HarfBuzz and canvas agree for all five runs")


if __name__ == "__main__":
    with TemporaryDirectory() as temporary:
        for flavor in ("ttf", "otf"):
            check(Path(sys.argv[1]), Path(sys.argv[2]), Path(temporary), flavor)
