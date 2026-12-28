#!/usr/bin/env bash
set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"

command -v docker >/dev/null 2>&1 || {
    echo "error: docker is not installed or not in PATH" >&2
    exit 1
}

mkdir -p "$OUT_DIR"

docker run --rm --privileged \
    -v "$ROOT_DIR:/src" \
    -v "$OUT_DIR:/out" \
    archlinux:latest \
    bash -euo pipefail -c '
        pacman-key --init
        pacman-key --populate archlinux
        pacman -Syu --noconfirm archiso base-devel git sudo pacman-contrib
        export WORK_DIR=/tmp/mbp2011-work
        export OUT_DIR=/out
        export REPO_DIR=/opt/mbp2011-repo
        /src/scripts/build-iso.sh
    '

echo "Done. ISO and .sha256 are in: $OUT_DIR"
