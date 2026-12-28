"""Check Quick Look in a logged-in macOS session.

By default, test the app's imported type declarations with unique identifiers
and suffixes. Use --native for actual .glyphs and .glyphspackage files without
temporary registrations. Neither mode changes plug-in elections or defaults.
Add --finder for interactive space-bar verification.
"""
import argparse
from pathlib import Path
import plistlib
import select
import shutil
import subprocess
import sys
import time
from tempfile import TemporaryDirectory
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[1]
REGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
APP = ROOT / "build/Tipus.app"
ART = ROOT / "Fixtures/Color/Gradients.glyphs"
TYPES = {"glyphs": "com.schriftgestaltung.glyphs", "glyphspackage": "com.glyphsapp.glyphspackage"}


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT, timeout=60)


def checked_metadata(bundle):
    """Fail if another app's declarations could be masking a broken build."""
    tree = bundle / "Contents"
    meta = plistlib.loads((tree / "Info.plist").read_bytes())
    imported = meta["UTImportedTypeDeclarations"]
    exported = meta.get("UTExportedTypeDeclarations", [])
    for suffix, uti in TYPES.items():
        matches = [item for item in imported + exported
                   if suffix in item["UTTypeTagSpecification"].get("public.filename-extension", [])]
        if len(matches) != 1 or matches[0] not in imported or matches[0]["UTTypeIdentifier"] != uti:
            sys.exit(f"Expected a single imported {uti} for .{suffix}")
        documents = [doc for doc in meta["CFBundleDocumentTypes"] if uti in doc["LSItemContentTypes"]]
        if (len(documents) != 1 or documents[0]["LSHandlerRank"] != "Alternate"
                or documents[0]["CFBundleTypeRole"] != "Editor"
                or documents[0].get("LSTypeIsPackage", False) != (suffix == "glyphspackage")):
            sys.exit(f"Incorrect document registration for {uti}")
    for kind in ("Preview", "Thumbnail"):
        info = tree / f"PlugIns/Tipus{kind}.appex/Contents/Info.plist"
        extension = plistlib.loads(info.read_bytes())["NSExtension"]
        supported = extension["NSExtensionAttributes"]["QLSupportedContentTypes"]
        if not set(TYPES.values()).issubset(supported):
            sys.exit(f"{kind} does not cover both native types")
    return meta


def isolate(directory, debug, meta):
    """Preserve the app's import and package rules but avoid installed editors."""
    token = uuid4().hex[:12]
    prefix = f"org.tipus.editor.check{token}"
    suffixes = {key: f"gs{index}{token[:6]}" for index, key in enumerate(TYPES)}
    private = {uti: f"{prefix}.{key}" for key, uti in TYPES.items()}
    bundle = directory / "ProofCheck.app"
    shutil.copytree(APP, bundle)
    info = bundle / "Contents/Info.plist"
    meta["CFBundleIdentifier"] = prefix
    meta["CFBundleName"] = meta["CFBundleDisplayName"] = "Tipus Preview Test"
    meta.pop("UTExportedTypeDeclarations", None)
    meta["CFBundleDocumentTypes"] = [
        dict(doc, LSItemContentTypes=[private[uti]])
        for doc in meta["CFBundleDocumentTypes"] for uti in doc["LSItemContentTypes"] if uti in private
    ]
    imports = {item["UTTypeIdentifier"]: item for item in meta["UTImportedTypeDeclarations"]}
    meta["UTImportedTypeDeclarations"] = [
        dict(imports[uti], UTTypeIdentifier=private[uti],
             UTTypeTagSpecification={"public.filename-extension": [suffixes[key]]})
        for key, uti in TYPES.items()
    ]
    info.write_bytes(plistlib.dumps(meta))
    extensions = list((bundle / "Contents/PlugIns").glob("*.appex"))
    if len(extensions) != 2:
        sys.exit("Expected exactly two Quick Look extensions in test copy")
    for extension in extensions:
        info = extension / "Contents/Info.plist"
        meta = plistlib.loads(info.read_bytes())
        meta["CFBundleIdentifier"] = prefix + "." + meta["CFBundleIdentifier"].split(".")[-1]
        attributes = meta["NSExtension"]["NSExtensionAttributes"]
        attributes["QLSupportedContentTypes"] = [
            private[t] for t in attributes["QLSupportedContentTypes"] if t in private
        ]
        info.write_bytes(plistlib.dumps(meta))
        if debug:
            shutil.copy2(ROOT / ".build/debug/TipusQuickLook",
                         extension / "Contents/MacOS/TipusQuickLook")
        run("codesign", "--force", "--sign", "-", "--entitlements", "Support/QuickLook.entitlements", extension)
    run("codesign", "--force", "--sign", "-", bundle)
    run("codesign", "--verify", "--deep", "--strict", bundle)
    return bundle, extensions, {key: (suffixes[key], private[uti]) for key, uti in TYPES.items()}


def inspect_in_finder(samples, package):
    print("Pasta de teste do Finder", samples)
    print("Use a barra de espaço e confira a marca TIPUS em cada prova.")
    print("Confira os dois degradês", "no arquivo e no pacote." if package else "no arquivo Degrades.")
    print("Percorra as quatro páginas da Quantico. Se tudo estiver correto, digite o primeiro")
    print("e o último número da faixa de glifos da página 4, separados por espaço. Prazo de 5 min.", flush=True)
    if not select.select([sys.stdin], [], [], 300)[0]:
        sys.exit("Finder não conferido no prazo.")
    if sys.stdin.readline().split() != ["217", "268"]:
        sys.exit("Prévia do Finder não confirmada. Miniaturas e prévias usam extensões distintas.")
    print("pass Finder (manual) TIPUS, gradients and Quantico 217–268 / 268")


def check_original_types(directory, probe, finder):
    samples = directory / "Originais"
    samples.mkdir()
    regular = samples / "Degrades.glyphs"
    package = samples / "Cor.glyphspackage"
    shutil.copyfile(ART, regular)
    run(ROOT / ".build/release/TipusExport", regular, "--save", package)
    failures = []
    for path in (regular, package):
        try:
            run(probe, path, TYPES[path.suffix[1:]], directory / (path.name + ".png"))
        except subprocess.CalledProcessError:
            failures.append(path.name)
    if failures:
        sys.exit("Unexpected Quick Look type or thumbnail for " + ", ".join(failures))
    if finder:
        shutil.copyfile(ROOT / "Fixtures/Quantico/Quantico-Regular.glyphs", samples / "Quantico.glyphs")
        inspect_in_finder(samples, package=True)


def validate(directory, args):
    run("codesign", "--verify", "--deep", "--strict", APP)
    meta = checked_metadata(APP)
    probe = directory / "thumbnail"
    run("swiftc", ROOT / "Scripts/validate_quicklook.swift", "-o", probe)
    if args.native:
        return check_original_types(directory, probe, args.finder)
    bundle, extensions, types = isolate(directory, args.debug, meta)
    try:
        run(REGISTER, "-f", bundle)
        for extension in extensions:
            run("pluginkit", "-a", extension)
        samples = directory / "Fontes"
        samples.mkdir()
        suffix, uti = types["glyphs"]
        color = samples / ("Degrades." + suffix)
        shutil.copyfile(ART, color)
        shutil.copyfile(ROOT / "Fixtures/Quantico/Quantico-Regular.glyphs", samples / ("Quantico." + suffix))
        shutil.copyfile(ROOT / "Fixtures/glyphsLib/GlyphsUnitTestSans.glyphs", samples / ("Legado." + suffix))
        # FontFile selects the package reader by suffix. Only check package
        # recognition here. Exercise the actual reader with --native.
        package_suffix, package_uti = types["glyphspackage"]
        package = directory / ("Package." + package_suffix)
        package.mkdir()
        # LaunchServices and the thumbnail agent update asynchronously.
        for attempt in range(5):
            time.sleep(1 + attempt)
            try:
                run(probe, package, package_uti, "--registration-only")
                run(probe, color, uti, directory / "isolated.png")
                break
            except subprocess.CalledProcessError:
                if attempt == 4:
                    raise
                color.touch()
        if args.finder:
            inspect_in_finder(samples, package=False)
    finally:
        for extension in extensions:
            subprocess.run(["pluginkit", "-r", extension], check=False, timeout=15)
        run(REGISTER, "-u", bundle)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--finder", action="store_true", help="require an interactive check of the space-bar previews")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--debug", action="store_true", help="substitute the debug provider in the isolated test")
    modes.add_argument("--native", action="store_true", help="use only original files and automatic type detection")
    options = parser.parse_args()
    if options.finder and not sys.stdin.isatty():
        parser.error("--finder requires an interactive terminal")
    with TemporaryDirectory(dir=ROOT / "build", prefix="PreviewCheck-") as folder:
        validate(Path(folder), options)
