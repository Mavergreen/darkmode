#!/bin/sh
# platform: host-agnostic
# tests/gc-check-test.sh — build/gc-check.sh against stand-in otools: it passes only a payload otool
# reads and finds no __objc_imageinfo in, and removes the payload otherwise.
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/gc-check.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok - $1"; }
bad() { echo "not ok - $1"; fail=1; }
tool() { printf '#!/bin/sh\n%s\n' "$2" > "$T/$1"; chmod +x "$T/$1"; }
tool clean 'echo "Load command 1"; echo "  sectname __text"'
tool marked 'echo "  sectname __objc_imageinfo"'
tool broken 'echo "otool: cannot read $2" >&2; exit 1'
case_() {   # case_ <name> <otool> <want-status> <want-payload: kept|removed>
    : > "$T/p.dylib"
    sh "$REPO/build/gc-check.sh" "$T/$2" "$T/p.dylib" >/dev/null 2>&1; st=$?
    if [ -e "$T/p.dylib" ]; then left=kept; else left=removed; fi
    got=pass; [ "$st" -eq 0 ] || got=fail
    if [ "$got" != "$3" ]; then bad "$1 (exit $st)"
    elif [ "$left" != "$4" ]; then bad "$1 (payload $left)"
    else ok "$1"; fi
}
case_ "a GC-neutral payload passes" clean pass kept
case_ "an __objc_imageinfo payload fails and is removed" marked fail removed
case_ "a payload otool cannot read fails and is removed" broken fail removed
if [ $fail = 0 ]; then echo "GC-CHECK OK"; else echo "GC-CHECK FAIL"; exit 1; fi
