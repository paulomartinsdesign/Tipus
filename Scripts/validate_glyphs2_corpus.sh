#!/bin/zsh
# Optional, reproducible test against upstream examples, outside the quick suite.
# Supply an existing directory of v2 files to run without downloading anything.
set -euo pipefail
cd "$(dirname "$0")/.."
export TIPUS_BUILD_JOBS=1 PYTHONDONTWRITEBYTECODE=1
export OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 OPENBLAS_NUM_THREADS=1
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
function run_with_background_priority() {
    /usr/sbin/taskpolicy -b /usr/bin/nice -n 12 "$@"
}
if (( $# == 0 )); then
    corpus="$scratch/corpus"
    mkdir "$corpus"
    run_with_background_priority .venv/bin/python -B - "$corpus" <<'PYTHON'
import hashlib
from pathlib import Path
import sys
import tarfile
from urllib.request import urlopen

corpus = Path(sys.argv[1])
archive = corpus.parent / "glyphslib-6.16.2.tar.gz"
url = "https://files.pythonhosted.org/packages/0b/3a/3d860a9de502177297fe8d05992769ba35f94d08dc05cff1df56f0f59d37/glyphslib-6.16.2.tar.gz"
digest = hashlib.sha256()
with urlopen(url, timeout=60) as response, archive.open("wb") as output:
    while chunk := response.read(1024 * 1024):
        output.write(chunk)
        digest.update(chunk)
if digest.hexdigest() != "a5bfa1f660517380928915f8b960d858e0015c6522b7adee95fb30d19e0e9203":
    raise SystemExit("Unexpected glyphsLib source archive")
with tarfile.open(archive, mode="r|gz") as tar:
    for entry in tar:
        if entry.isfile() and "/tests/" in entry.name and entry.name.endswith(".glyphs"):
            content = tar.extractfile(entry).read()
            if b".formatVersion" not in content:
                with (corpus / Path(entry.name).name).open("xb") as file:
                    file.write(content)
if len(list(corpus.glob("*.glyphs"))) != 71:
    raise SystemExit("Expected 71 Glyphs 2 documents")
PYTHON
elif (( $# == 1 )); then
    corpus="$1"
else
    echo "usage: $0 [DIRECTORY]" >&2
    exit 2
fi
run_with_background_priority Scripts/swift_build.sh -c release --target TipusCore
bin="$(swift build -c release --show-bin-path)"
run_with_background_priority swiftc -I "$bin/Modules" Scripts/check_glyphs2_copy.swift \
    "$bin"/TipusCore.build/*.swift.o -o "$scratch/probe"
run_with_background_priority .venv/bin/python -B Scripts/validate_glyphs2_copy.py "$scratch/probe" "$corpus"/*.glyphs
