#!/bin/zsh
# AppKit smoke test. Run in a logged-in macOS session.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift_build.sh --product Tipus
bin="$PWD/.build/debug"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
# Link the editor and core without the application's main event loop.
grep -v '/main.swift.o$' "$bin/Tipus.product/Objects.LinkFileList" > "$scratch/objects.txt"
probes=(vertical mixed instance gradients truetype parameter legacy proof alignment marks nodes interactions eraser toolbar shortcuts fontinfo menus welcome preview resize inspector stems layers compiled vectorpaste safety audit providers)
if (( $# )); then probes=("$@"); fi
for probe in "${probes[@]}"; do
    if [[ "$probe" == providers ]]; then
        swiftc -I "$bin/Modules" Scripts/validate_preview_reader.swift \
            Sources/TipusQuickLook/{PreviewProvider,ThumbnailProvider}.swift \
            -Xlinker -filelist -Xlinker "$scratch/objects.txt" -o "$scratch/probe"
        "$scratch/probe"
        continue
    fi
    metadata=()
    if [[ "$probe" == welcome && -n "${TIPUS_WELCOME_IMAGES:-}" ]]; then
        # Use the app version without registering a second copy of the app.
        version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)
        /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $version" "$scratch/view.plist"
        metadata=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$scratch/view.plist")
    fi
    swiftc "${metadata[@]}" -I "$bin/Modules" "Scripts/validate_${probe}_editor.swift" \
        -Xlinker -filelist -Xlinker "$scratch/objects.txt" -o "$scratch/probe"
    if [[ "$probe" == marks ]]; then
        "$scratch/probe" "$scratch/AnchorQA.glyphs"
        Scripts/swift_build.sh --product TipusExport
        .venv/bin/python -B Scripts/validate_mark_positions.py "$bin/TipusExport" "$scratch/AnchorQA.glyphs"
    elif [[ "$probe" == legacy ]]; then
        "$scratch/probe" "$scratch/Edited.glyphs"
        .venv/bin/python -B - "$scratch/Edited.glyphs" <<'PYTHON'
from pathlib import Path
import sys
import openstep_plist

text = Path(sys.argv[1]).read_text(encoding="utf-8-sig")
raw = openstep_plist.loads(text, use_numbers=True)
assert ".formatVersion" not in raw
assert raw["userData"]["vendor"][:2] == ["007", 7]
assert raw["instances"][0]["customParameters"][0]["extension"] == 42
assert raw["instances"][0]["instanceInterpolations"] == {"M": "{0.75, 0.25}", "H": "{0.25, 0.75}"}
assert raw["kerning"] == {"M": {"A": {"A": -20}, "B": {"A": -5.5}}, "H": {"B": {"B": -102}}}
import glyphsLib
font = glyphsLib.loads(text)
a = font.glyphs["A"].layers["M"]
assert a.width == 525 and a.paths[0].nodes[0].position.x == 15.125
assert a.background.paths[0].nodes[1].position.y == 755 and a.anchors["top"].position.y == 760
assert list(font.glyphs["B"].layers["M"].components[0].transform) == [1.25, 0, 0.125, 1, 20.5, -10]
assert font.instances[0].active is False or font.instances[0].active == 0
assert font.masters[0].name == "Text" and font.masters[0].capHeight == 713
print("pass independent legacy reader verifies original v2 structure and edits")
PYTHON
    elif [[ "$probe" == truetype ]]; then
        "$scratch/probe" "$scratch/Instructions.glyphs"
        .venv/bin/python -B - "$scratch/Instructions.glyphs" <<'PYTHON'
import sys
from glyphsLib import GSFont

layer = GSFont(sys.argv[1]).glyphs["A"].layers[0]
assert [h.type for h in layer.hints] == ["Stem", "TTSnap", "TTStem", "TTShift", "TTInterpolate", "TTSnap"]
assert [h.horizontal for h in layer.hints] == [False, True, True, True, True, False]
hint = layer.hints[4]
assert (tuple(hint.origin), tuple(hint.target), tuple(hint.other1)) == ((0, 0), (0, 5), (0, 1))
assert (hint.targetNode.position.x, hint.targetNode.position.y) == (200, 100)
print("pass glyphsLib resolves edited TrueType records and the new interpolation target")
PYTHON
    else
        "$scratch/probe"
    fi
done
