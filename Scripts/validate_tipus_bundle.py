"""Read-only verification of a locally assembled Tipus application."""
from pathlib import Path
import plistlib
import subprocess
import sys

from bundle_source import source_digest
from validate_quicklook import checked_metadata

root = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "build/Tipus.app"
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
metadata = checked_metadata(app)
print("pass L-07 Quick Look document types and package declarations")
icon = app / "Contents/Resources/AppIcon.icns"
if metadata.get("CFBundleIconFile") not in ("AppIcon", "AppIcon.icns"):
    raise SystemExit("O Info.plist não aponta para o ícone do Tipus.")
if not icon.is_file() or icon.read_bytes() != (root / "Support/AppIcon.icns").read_bytes():
    raise SystemExit("O ícone no pacote não corresponde a Support/AppIcon.icns.")
print("pass AppIcon.icns idêntico ao ícone do projeto")
notices = app / "Contents/Resources/Licenses"
texts = [root / "LICENSE", root / "THIRD_PARTY.md", *sorted((root / "LICENSES").glob("*.txt"))]
for path in texts:
    if (notices / path.name).read_bytes() != path.read_bytes():
        raise SystemExit("Aviso divergente: " + path.name)
print("pass L-01 e L-05", len(texts), "arquivos de licença e avisos idênticos no pacote")
extensions = list((app / "Contents/PlugIns").glob("*.appex"))
if len(extensions) != 2:
    raise SystemExit("Faltam extensões do Quick Look")
identifiers = {
    app: "org.tipus.editor",
    app / "Contents/PlugIns/TipusPreview.appex": "org.tipus.editor.preview",
    app / "Contents/PlugIns/TipusThumbnail.appex": "org.tipus.editor.thumbnail",
}
for bundle, expected in identifiers.items():
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != expected:
        raise SystemExit("Identificador inesperado em " + bundle.name)
    product = "Tipus" if bundle == app else "TipusQuickLook"
    binary = bundle / "Contents/MacOS" / product
    if info.get("CFBundleExecutable") != product or not binary.is_file():
        raise SystemExit("Executável inesperado em " + bundle.name)
    if bundle != app:
        principal = info["NSExtension"].get("NSExtensionPrincipalClass")
        if principal != bundle.stem + "Provider":
            raise SystemExit("Classe de extensão inesperada em " + bundle.name)
    executable = binary.read_bytes()
    if b"/Users/" in executable or b".venv/bin/python" in executable:
        raise SystemExit("P-03 caminho local em " + bundle.name)
    print("pass P-03", expected)
if metadata.get("TipusSourceSHA256") != source_digest():
    raise SystemExit("Os arquivos de compilação mudaram. Recompile o pacote.")
print("pass E-02 SHA-256 dos arquivos de compilação", metadata["TipusSourceSHA256"])
print("Revisão", metadata["TipusSourceRevision"])
