#!/bin/zsh
# Exports every Fixtures/*/*.glyphs with TipusExport and validates the
# result against its source with Scripts/validate_ttf.py (fontTools + glyphsLib).
# Glyphs 3 fixtures are also opened and saved, and compared with
# Scripts/roundtrip_glyphs.py.
# Glyphs listed in Fixtures/known-issues.txt are reported without failing.
# Extra arguments go to validate_ttf.py, e.g. --ttx build/ttx or --verbose.
set -uo pipefail
cd "$(dirname "$0")/.."

Scripts/swift_build.sh --product TipusExport >/dev/null || exit 1
EXPORT=".build/debug/TipusExport"
OUT="${TMPDIR:-/tmp}/tipus-validate"
mkdir -p "$OUT"

failed=0
for source in Fixtures/*/*.glyphs; do
    ttf="$OUT/$(basename "${source%.glyphs}").ttf"
    if ! "$EXPORT" "$source" "$ttf" >/dev/null; then
        echo "FAIL  export of $source"; failed=1; continue
    fi
    # glyphsLib reads formats 2 and 3 only: format 4 files are exported, not compared.
    if grep -q '^\.formatVersion = 4;' "$source"; then
        echo "$(basename "$ttf") ← $(basename "$source")"
        echo "  skip  glyphsLib does not read format 4; exported only"
        echo; continue
    fi
    known=()
    while read -r file glyph reason; do
        [[ "$file" == "$(basename "$source")" ]] && known+=(--known "$glyph=$reason")
    done < <(grep -v '^#' Fixtures/known-issues.txt)
    .venv/bin/python Scripts/validate_ttf.py "$source" "$ttf" "${known[@]}" "$@" || failed=1
    # Open and save; Glyphs 3 files must come back without data changes.
    if grep -q '^\.formatVersion = 3;' "$source"; then
        saved="$OUT/$(basename "$source")"
        "$EXPORT" "$source" --save "$saved" >/dev/null &&
            .venv/bin/python Scripts/roundtrip_glyphs.py "$source" "$saved" || failed=1
    fi
    echo
done
.venv/bin/python Scripts/validate_legacy_save.py "$EXPORT" Fixtures/glyphsLib/GlyphsUnitTestSans.glyphs || failed=1
.venv/bin/python Scripts/validate_manual_interpolation.py "$EXPORT" || failed=1
.venv/bin/python Scripts/validate_glyphs2_recovery.py "$EXPORT" || failed=1
.venv/bin/python Scripts/validate_feature_names.py "$EXPORT" Fixtures/glyphsLib/GlyphsUnitTestSans.glyphs || failed=1
.venv/bin/python Scripts/validate_vertical_metrics.py "$EXPORT" || failed=1
.venv/bin/python Scripts/validate_color_gradients.py "$EXPORT" || failed=1
.venv/bin/python Scripts/validate_tt_programs.py "$EXPORT" || failed=1
exit $failed
