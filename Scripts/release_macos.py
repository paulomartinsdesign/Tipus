"""Check locally by default. Only --submit contacts Apple's notarization service."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def output(*args):
    return subprocess.check_output(args, cwd=ROOT, stderr=subprocess.STDOUT, text=True).strip()


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT)


def verify(app):
    run(sys.executable, "-B", "Scripts/validate_tipus_bundle.py", app)


def check_release(app, identity):
    problems = []
    revision = plistlib.loads((app / "Contents/Info.plist").read_bytes())["TipusSourceRevision"]
    if not (ROOT / ".git").exists():
        problems.append("A cópia não possui um commit Git de origem.")
    else:
        if revision != output("git", "rev-parse", "HEAD") or output("git", "status", "--porcelain"):
            problems.append("Compile o commit de distribuição com a árvore de trabalho limpa.")
        if not output("git", "tag", "--points-at", "HEAD"):
            problems.append("Falta a tag que identifica a versão de distribuição.")
    identities = dict(re.findall(r'([A-Fa-f0-9]{40}) "(Developer ID Application: [^"]+)"',
                                 output("security", "find-identity", "-v", "-p", "codesigning")))
    if not identities:
        problems.append("Nenhuma identidade Developer ID Application disponível no chaveiro.")
    elif identity and identity not in identities and identity not in identities.values():
        problems.append("O certificado solicitado não é um Developer ID Application disponível.")
    for tool in ("notarytool", "stapler"):
        if subprocess.run(["xcrun", "--find", tool], capture_output=True).returncode:
            problems.append("Ferramenta ausente no Mac: " + tool)
    if problems:
        raise SystemExit("\n".join(problems))
    return revision


def sign(app, identity):
    args = ["codesign", "--force", "--sign", identity, "--options", "runtime",
            "--timestamp=none" if identity == "-" else "--timestamp"]
    extensions = sorted((app / "Contents/PlugIns").glob("*.appex"))
    for ext in extensions:
        run(*args, "--entitlements", "Support/QuickLook.entitlements", ext)
    run(*args, app)
    verify(app)
    for item in [*extensions, app]:
        info = output("codesign", "-dv", "--verbose=4", item)
        if "runtime" not in info or (identity != "-" and
                                    ("Authority=Developer ID Application:" not in info or "Timestamp=" not in info)):
            raise SystemExit("Assinatura incompleta em " + item.name)
    print("pass E-02 Hardened Runtime no app e nas duas extensões")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="verificar os requisitos sem assinar nem enviar")
    mode.add_argument("--rehearse", action="store_true", help="ensaiar localmente com assinatura ad hoc temporária")
    mode.add_argument("--submit", action="store_true", help="assinar, enviar à Apple, anexar o ticket e criar o ZIP")
    parser.add_argument("--app", type=Path, default=ROOT / "build/Tipus.app")
    parser.add_argument("--identity", help="nome completo ou hash do certificado Developer ID Application")
    parser.add_argument("--profile", help="nome do perfil do notarytool no Chaves do macOS")
    args = parser.parse_args()
    if args.submit and not (args.identity and args.profile):
        parser.error("--submit exige --identity e --profile")
    original = args.app.resolve()
    verify(original)
    if not args.rehearse:
        revision = check_release(original, args.identity)
        if not args.submit:
            print("Pré-requisitos locais verificados. Nenhum envio realizado.")
            return
        destination = ROOT / "build" / ("Tipus-" + revision[:12] + ".zip")
        if destination.exists():
            raise SystemExit("O pacote de distribuição já existe. Confira a versão antes de prosseguir.")
    with TemporaryDirectory(dir=ROOT / "build", prefix=".dist-") as folder:
        app = Path(folder) / "Tipus.app"
        shutil.copytree(original, app, symlinks=True)
        sign(app, "-" if args.rehearse else args.identity)
        if args.rehearse:
            print("Ensaio local concluído. Nenhum envio ou notarização.")
            return
        archive = Path(folder) / "submit.zip"
        run("ditto", "-c", "-k", "--keepParent", app, archive)
        response = subprocess.run(["xcrun", "notarytool", "submit", archive,
                                   "--keychain-profile", args.profile, "--wait", "--output-format", "json"],
                                  stdout=subprocess.PIPE, text=True, check=True)
        receipt = json.loads(response.stdout)
        print("ID do envio", receipt["id"])
        if receipt["status"] != "Accepted":
            raise SystemExit("Notarização não aprovada. Consulte o registro do notarytool.")
        run("xcrun", "stapler", "staple", app)
        run("xcrun", "stapler", "validate", app)
        verify(app)
        run("spctl", "--assess", "--type", "execute", "--verbose=2", app)
        final = Path(folder) / "final.zip"
        run("ditto", "-c", "-k", "--keepParent", app, final)
        os.link(final, destination)
        print(destination.name, hashlib.sha256(destination.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
