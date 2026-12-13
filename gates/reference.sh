#!/bin/sh
# platform: macOS-only -- runs on Mojave 10.14, the design oracle
# gates/reference.sh [OUTDIR] — run on a modern Mac (10.14+, Dark Mode).
# Draws every catalogue entry in this Mac's Aqua and DarkAqua, checks the
# rules against native (a rule native breaks is a wrong rule: fix its probe,
# or mark it "ours only" with the reason; never widen a tolerance), and writes
# gates/reference/macos-<version>.txt with the probe values and the hash of
# the gate sources that `gates/check-reference.sh` compares. Renders and contact-sheet.png go to
# OUTDIR (default $TMPDIR/gates).
set -eu
DIR=$(cd "$(dirname "$0")" && pwd)
# Everything the reference values depend on, hashed together; `make
# gates-check` compares this (sh gates/reference.sh --hash) with the file's.
gates_hash() {
    (cd "$DIR" && cat gate.h gate.m catalogue.h catalogue.m harness.m pinned.m host_main.m) | shasum -a 256 | cut -d' ' -f1
}
if [ "${1:-}" = --hash ]; then gates_hash; exit 0; fi
OUT=${1:-${TMPDIR:-/tmp}/gates}
mkdir -p "$OUT" "$DIR/reference"
ver=$(sw_vers -productVersion)
bin="$OUT/gate-reference"
# Apple's clang for this host: the PATH clang may be the 10.9 cross compiler.
/usr/bin/clang -DGATE_HOST=1 -fno-objc-arc -Wno-deprecated-declarations -framework Cocoa \
    -I"$DIR" -o "$bin" "$DIR/host_main.m" "$DIR/gate.m" "$DIR/harness.m" "$DIR/catalogue.m" "$DIR/pinned.m"
st=0
"$bin" "$OUT" "$OUT/values.txt" > "$OUT/report.txt" || st=$?
cat "$OUT/report.txt"
[ $st -eq 0 ] || exit $st
ref="$DIR/reference/macos-$ver.txt"
{
    echo "# gates-sha256 $(gates_hash)"
    echo "# os $ver"
    cat "$OUT/values.txt"
} > "$ref"
echo "wrote $ref; contact sheet $OUT/contact-sheet.png"
