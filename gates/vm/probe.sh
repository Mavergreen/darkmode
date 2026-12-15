#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# gates/vm/probe.sh <pid> <bundle-id> <out> — on the VM, coverage on: the
# running app's view tree (gates/vm/viewtree.m) into <out>, with no debugger.
# Builds the probe as a dylib in the MIP dir (DS_VIEWTREE_DYLIB: a sandboxed
# app such as Calendar can load from there, not from /tmp), asks the app's
# payload for the tree (gates/vm/viewtree-post: a notification for that pid),
# and waits for it in the app's temp dir (its own, or its sandbox's
# <bundle-id>/). An app busy launching may miss the ask: up to TRIES asks.
# The dylib and the app's copy of the tree are removed whatever happens.
# Exit 0 with <out> written, else 1.
# Env: TRIES (3), WAIT (seconds per ask, 5), MIPDIR (/usr/share/mip), APPTMP
# (getconf DARWIN_USER_TEMP_DIR), POST (/tmp/dmgate/viewtree-post), CC (cc),
# DYLIB (a built probe, such as <build>/gates/vm/viewtree.dylib: then no CC),
# SUDO ("sudo -n"; empty for tests).
set -u
[ $# -eq 3 ] || { echo "usage: $0 <pid> <bundle-id> <out>" >&2; exit 2; }
pid=$1 bid=$2 out=$3
HERE=$(cd "$(dirname "$0")" && pwd)
TRIES=${TRIES:-3} WAIT=${WAIT:-5} MIPDIR=${MIPDIR:-/usr/share/mip}
APPTMP=${APPTMP:-$(getconf DARWIN_USER_TEMP_DIR)} POST=${POST:-/tmp/dmgate/viewtree-post}
CC=${CC:-cc} DYLIB=${DYLIB:-} SUDO=${SUDO-sudo -n}
lib="$MIPDIR/dmgate-vt-viewtree.dylib"   # ds_coverage.h: DS_VIEWTREE_DYLIB
build=$(mktemp -d "${TMPDIR:-/tmp}/dmgate-vt.XXXXXX") || exit 1
trees() { echo "$APPTMP/viewtree-$pid.txt"; echo "$APPTMP/$bid/viewtree-$pid.txt"; }
clean() { $SUDO rm -f "$lib"; rm -rf "$build"; for t in $(trees); do rm -f "$t"; done; }
trap clean EXIT
trap 'exit 1' HUP INT TERM
for t in $(trees); do rm -f "$t"; done
if [ -n "$DYLIB" ]; then cp "$DYLIB" "$build/vt.dylib" || exit 1
else $CC -O2 -dynamiclib -framework Cocoa -framework QuartzCore -o "$build/vt.dylib" "$HERE/viewtree.m" || exit 1; fi
$SUDO cp "$build/vt.dylib" "$lib" || exit 1
n=0
while [ $n -lt "$TRIES" ]; do
    n=$((n + 1))
    "$POST" "$pid" || exit 1
    w=0
    while [ $w -lt "$WAIT" ]; do
        for t in $(trees); do
            # written whole on the app's main thread; a moment for it to close
            [ -s "$t" ] && { sleep 1; cp "$t" "$out" && exit 0; }
        done
        sleep 1; w=$((w + 1))
    done
    echo "probe: no view tree from $pid after ask $n" >&2
done
exit 1
