#!/usr/bin/env bash
# themectl.sh — run the themectl Go tool (source in ./themectl/, commands
# listed in themectl/main.go), building it first when the binary is missing
# or older than its source.
#
# The binary lives per machine in ~/.cache/themectl, so the repo only carries
# source and a pull is picked up on the next call. Standard library only: the
# build needs Go (pkglist.txt) but no network.

set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/themectl" && pwd)"
BIN="${XDG_CACHE_HOME:-$HOME/.cache}/themectl/themectl"

stale() {
    [ -x "$BIN" ] || return 0
    [ -n "$(find "$SRC" -maxdepth 1 \( -name '*.go' -o -name go.mod \) -newer "$BIN" -print -quit)" ]
}

if stale; then
    if ! command -v go > /dev/null; then
        echo "themectl.sh: Go is not installed (pacman -S go)" >&2
        exit 127
    fi
    mkdir -p "$(dirname "$BIN")"
    # Build to a private name and rename, so two callers racing here never
    # run a half-written binary.
    tmp="$BIN.$$"
    if ! (cd "$SRC" && go build -trimpath -o "$tmp" .) >&2; then
        rm -f "$tmp"
        echo "themectl.sh: build failed" >&2
        exit 1
    fi
    mv -f "$tmp" "$BIN"
fi

exec "$BIN" "$@"
