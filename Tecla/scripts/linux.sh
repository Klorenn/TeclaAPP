#!/bin/bash
# Runs a command on Linux, in Docker, against this package: e.g.
#   scripts/linux.sh swift build --target TeclaKit
#   scripts/linux.sh swift test --filter TeclaKitTests
# The whole repository is mounted read-only (the tests read docs/datos-reales); `swift build`,
# `swift test` and `swift run` build into the named volume `tecla-linux-build` (--scratch-path),
# so the Mac's .build is never touched and the Linux build is kept between runs
# (`docker volume rm tecla-linux-build` starts afresh).
# The image is swift:6.4.3 with libudev-dev (hidapi's Linux backend needs its headers), built
# once from scripts/linux.Dockerfile into a local image whose tag follows that file's contents.
set -euo pipefail
cd "$(dirname "$0")/../.."

if [[ $# -eq 0 ]]; then
    echo "Uso: scripts/linux.sh <orden> [argumentos…]" >&2
    exit 64
fi

args=("$@")
if [[ $# -ge 2 && $1 == swift && $2 =~ ^(build|test|run)$ ]]; then
    args=(swift "$2" --scratch-path /build "${@:3}")
fi

dockerfile=Tecla/scripts/linux.Dockerfile
image="tecla-linux:$(cksum < "$dockerfile" | cut -d" " -f1)"
if ! docker image inspect "$image" >/dev/null 2>&1; then
    docker build -q -t "$image" -f "$dockerfile" Tecla/scripts >&2
fi

exec docker run --rm -v "$PWD:/src:ro" -v tecla-linux-build:/build -w /src/Tecla "$image" "${args[@]}"
