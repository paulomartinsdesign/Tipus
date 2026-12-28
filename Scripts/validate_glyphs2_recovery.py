"""Test the v2 CLI with an independent writer emulating Glyphs 3.5's resets."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import openstep_plist

from validate_manual_interpolation import original, check_output


KEY = "com.myglyphs.glyphs2Recovery.v1"


def verify(cli, folder):
    def copy(src, dst, *flags):
        subprocess.run([cli, src, "--save-v2", dst, *flags], check=True, stdout=subprocess.DEVNULL)

    def load(path):
        return openstep_plist.loads(path.read_text(), use_numbers=True)

    source = folder / "Legacy.glyphs"
    plain = folder / "Plain.glyphs"
    protected = folder / "Protected.glyphs"
    resaved = folder / "Resaved.glyphs"
    recovered = folder / "Recovered.glyphs"
    font = original()
    font["glyphs"][0]["layers"][0]["anchors"] = [
        dict(name="top", position="{120, 760}", userData={"note": "007", "typed": [1, "1", b"\x00\x01"]})
    ]
    # The manual interpolation fixture needs matching anchors on both masters.
    font["glyphs"][0]["layers"][1]["anchors"] = [dict(name="top", position="{160, 860}")]
    source.write_text(openstep_plist.dumps(font))
    initial = source.read_bytes()
    copy(source, plain)
    assert plain.read_bytes() == initial

    copy(source, protected, "--protect-v2", "yes")
    external = load(protected)
    assert KEY in external["userData"]
    assert "userData" not in external["glyphs"][0]["layers"][0]["anchors"][0]
    assert external["instances"] == load(source)["instances"]
    # Glyphs 3.5 (3532) keeps scalar values but rewrites manual pairs as zero.
    for instance in external["instances"][2:]:
        instance["instanceInterpolations"] = {mid: 0 for mid in instance["instanceInterpolations"]}
    external["familyName"] = "Revised"
    external["userData"]["otherEditor"] = "009"
    resaved.write_text(openstep_plist.dumps(external))
    copy(resaved, recovered, "--protect-v2", "no")
    expected = load(source)
    expected["familyName"] = "Revised"
    expected["userData"]["otherEditor"] = "009"
    assert load(recovered) == expected
    # Use the still-protected file directly in the exporter. Validate the
    # horizontal advance, kerning, outline bounds and cap height independently.
    for fmt in ("ttf", "otf"):
        dest = folder / fmt
        dest.mkdir()
        subprocess.run([cli, resaved, "--out", dest, "--format", fmt, "--backend", "native"],
                       check=True, stdout=subprocess.DEVNULL)
        check_output(dest, fmt)
    for flags in (["--protect-v2", "yes", "--save", plain], ["--save-v2", plain, "--protect-v2", "bad"],
                  ["--save-v2", source], ["--save-v2", plain, "--instance-index", "0"]):
        result = subprocess.run([cli, source, *flags], capture_output=True)
        assert result.returncode != 0, flags
        assert source.read_bytes() == plain.read_bytes() == initial
    print("Verified native v2 recovery, external edits and six static TTF/OTF exports")


if __name__ == "__main__":
    with TemporaryDirectory() as tmp:
        verify(Path(sys.argv[1]).resolve(), Path(tmp))
