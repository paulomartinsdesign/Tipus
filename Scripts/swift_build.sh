#!/bin/zsh
# Leave normal SwiftPM builds alone. In a low-load validation session, also
# bound the threads used by whole-module optimization in release builds.
set -euo pipefail
# The bundle and AppKit probes use SwiftPM's native object layout.
build_system=()
if swift build --help | grep -q 'default: swiftbuild'; then
    build_system=(--build-system native)
fi
jobs_limit=${TIPUS_BUILD_JOBS:-${MYGLYPHS_BUILD_JOBS:-}}
if [[ -z "$jobs_limit" ]]; then
    exec swift build "${build_system[@]}" "$@"
fi
if [[ "$jobs_limit" != <1-> ]]; then
    echo 'TIPUS_BUILD_JOBS must be a positive integer' >&2
    exit 2
fi
flags=(-j "$jobs_limit")
if [[ " $* " == *" release "* ]]; then
    flags+=(-Xswiftc -num-threads -Xswiftc "$jobs_limit")
fi
exec swift build "${build_system[@]}" "${flags[@]}" "$@"
