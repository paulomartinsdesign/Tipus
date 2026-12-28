#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

echo "→ Compilando (release)…"
fingerprint="$(python3 -B Scripts/bundle_source.py)"
Scripts/swift_build.sh -c release

DEST="build/Tipus.app"
if [[ "${TIPUS_QA_BUILD:-0}" == 1 ]]; then DEST="build/qa-auditoria/Tipus.app"; fi
echo "→ Montando bundle…"
mkdir -p "${DEST:h}"
staging="$(mktemp -d "${DEST:h}/.tipus-build.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
APP="$staging/Tipus.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/Tipus" "$APP/Contents/MacOS/Tipus"
cp "Support/Info.plist" "$APP/Contents/Info.plist"
# Bundle the approved icon directly so builds preserve the same artwork.
cp "Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
chmod +x "$APP/Contents/MacOS/Tipus"

# Quick Look: the same extension binary in a thumbnail and a preview bundle.
for KIND in Thumbnail Preview; do
  EXT="$APP/Contents/PlugIns/Tipus$KIND.appex"
  mkdir -p "$EXT/Contents/MacOS"
  cp ".build/release/TipusQuickLook" "$EXT/Contents/MacOS/TipusQuickLook"
  cp "Support/QuickLook$KIND-Info.plist" "$EXT/Contents/Info.plist"
done

# SwiftPM retains absolute source paths in Mach-O debug symbols. Strip only
# the bundled copies, before signing. Keep the originals for local debugging.
for binary in "$APP"/Contents/MacOS/* "$APP"/Contents/PlugIns/*.appex/Contents/MacOS/*; do
  xcrun strip -S "$binary"
  if LC_ALL=C grep -aFq '/Users/' "$binary"; then
    echo "Caminho local encontrado no executável: $binary" >&2
    exit 1
  fi
done

# Include the project license and third-party notices in the signed resources.
notices="$APP/Contents/Resources/Licenses"
mkdir -p "$notices"
cp LICENSE LICENSES/*.txt THIRD_PARTY.md "$notices/"
# An extracted archive can be inside another repository. Only record our own revision.
revision=unknown
if [[ -e .git && "$(git rev-parse --show-toplevel 2>/dev/null)" == "${PWD:A}" ]]; then
    revision="$(git rev-parse --verify HEAD 2>/dev/null || echo unknown)"
    inputs=(Sources Support Package.swift build-app.sh Scripts/swift_build.sh Scripts/bundle_source.py
            Scripts/validate_tipus_bundle.py Scripts/validate_quicklook.py Scripts/replace_local_bundle.py
            LICENSES THIRD_PARTY.md LICENSE)
    if [[ -n "$(git status --porcelain -- "${inputs[@]}")" ]]; then
        revision="$revision-dirty"
    fi
fi
/usr/libexec/PlistBuddy -c "Add :TipusSourceRevision string $revision" "$APP/Contents/Info.plist"

/usr/libexec/PlistBuddy -c "Add :TipusSourceSHA256 string $fingerprint" "$APP/Contents/Info.plist"

echo "→ Assinando (ad-hoc)…"
for EXT in "$APP"/Contents/PlugIns/*.appex; do
  codesign --force --sign - --entitlements Support/QuickLook.entitlements "$EXT"
done
codesign --force --sign - "$APP"

# Refuse a broken bundle before replacing the previous local build.
python3 -B Scripts/validate_tipus_bundle.py "$APP"
python3 -B Scripts/replace_local_bundle.py "$APP" "$DEST"
echo "✓ Pronto: $DEST"
echo "  Abra com: open \"$DEST\""
