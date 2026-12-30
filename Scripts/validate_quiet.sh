#!/bin/zsh
# One build or verification at a time. Use a background scheduling policy for
# this process tree only. No persistent changes to the Mac or to SwiftPM.
set -euo pipefail
cd "$(dirname "$0")/.."
export TIPUS_BUILD_JOBS=1 PYTHONDONTWRITEBYTECODE=1
export OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 OPENBLAS_NUM_THREADS=1
if [[ $# -gt 1 || (${1:-} != "" && ${1:-} != --release) ]]; then
    echo "usage: $0 [--release]" >&2
    exit 2
fi
function run_with_background_priority() {
    /usr/sbin/taskpolicy -b /usr/bin/nice -n 12 "$@"
}
run_with_background_priority Scripts/swift_build.sh
run_with_background_priority .build/debug/TipusSelfTest
run_with_background_priority Scripts/validate_text_editor.sh
run_with_background_priority .venv/bin/python -B Scripts/validate_compiled_import.py .build/debug/TipusExport
run_with_background_priority python3 -B Scripts/validate_export_safety.py .build/debug/TipusExport
run_with_background_priority .venv/bin/python -B Scripts/validate_provenance.py
run_with_background_priority Scripts/validate_fixtures.sh
run_with_background_priority swift Scripts/validate_proof_cli.swift .build/debug/TipusExport
if [[ ${1:-} == --release ]]; then
    run_with_background_priority ./build-app.sh
    run_with_background_priority python3 -B Scripts/validate_tipus_bundle.py
    # Release binaries have no embedded paths to the project environment.
    if [[ -z "${TIPUS_PYTHON:-}" && -x .venv/bin/python ]]; then
        export TIPUS_PYTHON="$PWD/.venv/bin/python"
    fi
    run_with_background_priority .build/release/TipusSelfTest
    run_with_background_priority swift Scripts/validate_proof_cli.swift .build/release/TipusExport
fi
