#!/bin/sh
# platform: macOS-only -- runs on Mojave 10.14, the design oracle
# capture.sh — build + run refdump on THIS (modern, Dark-Mode-capable) Mac and
# write a reference catalogue into ../catalogues/, named by the OS version.
#
# Usage (on a 10.14+ Mac, e.g. over the NFS-shared repo):
#     cd work/darkmode/reference/dump && ./capture.sh
#
# The output lands in work/darkmode/reference/catalogues/macos-<version>.dark,
# which — being in the shared repo — shows up on the 10.9 box automatically.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
OUTDIR="$DIR/../catalogues"
mkdir -p "$OUTDIR"

ver="$(sw_vers -productVersion)"                 # e.g. 26.0  or  10.14.6
out="$OUTDIR/macos-${ver}.dark"

# Apple's clang: the PATH clang may be the 10.9 cross compiler
/usr/bin/clang -framework Cocoa -o /tmp/refdump "$DIR/refdump.m"
/tmp/refdump > "$out"

echo "wrote $out"
echo "--- first lines ---"
head -8 "$out"
