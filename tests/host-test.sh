#!/bin/sh
# platform: host-agnostic
# tests/host-test.sh — the tests that need no 10.9: on any host the shell-only tests; on a modern
# Mac also the host tools (preset host) and their tests (label host).
SRC=$(cd "$(dirname "$0")/.." && pwd)
cd "$SRC" || exit 1
fail=0
for t in gates/test_ratchet.sh gates/test_suite.sh; do
    out=$(sh "$t" 2>&1); st=$?
    printf '%s\n' "$out" | tail -1
    [ $st -eq 0 ] || { printf '%s\n' "$out"; fail=1; }
done
# proof/records is plain C: the package build runs it on whatever host builds the bundle
T=$(mktemp -d "${TMPDIR:-/tmp}/host-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
# with DARKMODE_TEST_BUILD (a built tree, for a box with no compiler: tests/vm-check.sh) its tool
if [ -n "${DARKMODE_TEST_BUILD:-}" ]; then
    cp "$DARKMODE_TEST_BUILD/proof/records" "$T/records" 2>"$T/cc.log"; built=$?
    whence="$DARKMODE_TEST_BUILD/proof/records"
else
    "${CC:-cc}" -std=c99 -O2 -Wall -o "$T/records" proof/records.c >"$T/cc.log" 2>&1; built=$?
    whence="proof/records.c with ${CC:-cc}"
fi
if [ $built -eq 0 ]; then
    out=$(sh proof/check-records.sh "$T/records" 2>&1) || { printf '%s\n' "$out"; fail=1; }
    printf '%s\n' "$out" | tail -1
    if "$T/records" params proof "$T/fixes.plist" && grep -q '^<plist version="1.0">$' "$T/fixes.plist" &&
       grep -q '<key>com\.apple\.ActivityMonitor</key>' "$T/fixes.plist"; then
        echo "RECORDS PARAMS OK"
    else
        echo "RECORDS PARAMS FAIL"; fail=1
    fi
else
    cat "$T/cc.log"; echo "RECORDS BUILD FAIL: $whence"; fail=1
fi
# tests/schedule-test.c (the sun and the Auto schedule) is plain C too: the same two ways
if [ -n "${DARKMODE_TEST_BUILD:-}" ]; then
    cp "$DARKMODE_TEST_BUILD/schedule-test" "$T/schedule-test" 2>"$T/cc2.log"; built=$?
    whence="$DARKMODE_TEST_BUILD/schedule-test"
else
    "${CC:-cc}" -std=c99 -O2 -Wall -Isrc -o "$T/schedule-test" tests/schedule-test.c src/ds_sun.c src/ds_schedule.c \
        src/ds_zonetab.c -lm >"$T/cc2.log" 2>&1; built=$?
    whence="tests/schedule-test.c with ${CC:-cc}"
fi
if [ $built -eq 0 ]; then
    out=$(cd "$T" && ./schedule-test 2>&1) || { printf '%s\n' "$out"; fail=1; }
    printf '%s\n' "$out" | tail -1
else
    cat "$T/cc2.log"; echo "SCHEDULE BUILD FAIL: $whence"; fail=1
fi
# the dictionaries Cocoa scripting reads on 10.9 (the payload's in System Events, the helper's): valid
# against sdef.dtd. A bad one would not raise on 10.9 (the registry logs it and skips it), but System
# Events would then have no dark mode, and nothing but a log line would say so: it fails here instead.
DTD=/System/Library/DTDs/sdef.dtd
if [ -f "$DTD" ] && command -v xmllint >/dev/null; then
    if out=$(xmllint --noout --dtdvalid "$DTD" resources/darkmode-systemevents.sdef helper/DarkMode.sdef 2>&1); then
        echo "SDEF OK"
    else
        printf '%s\n' "$out"; echo "SDEF FAIL"; fail=1
    fi
else
    echo "SDEF SKIP: needs xmllint and $DTD"
fi
modern=
if [ "$(uname -s)" = Darwin ]; then
    # platform: guarded macOS-only call -- uname said Darwin
    case "$(sw_vers -productVersion)" in 10.9|10.9.*) ;; *) modern=1 ;; esac
fi
if [ -n "$modern" ]; then
    # one build dir per checkout: a cache CMake made from another tree refuses this one
    B=${TMPDIR:-/tmp}/darkmode-host-$(printf %s "$SRC" | cksum | cut -d " " -f 1)
    PATH=/usr/local/mavergreen/bin:$PATH
    shipyard-cmake --preset host -B "$B" >"$B.configure.log" 2>&1 || { cat "$B.configure.log"; exit 1; }
    shipyard-cmake --build "$B" >"$B.build.log" 2>&1 || { tail -40 "$B.build.log"; exit 1; }
    shipyard-ctest --test-dir "$B" -L host --output-on-failure || fail=1
else
    echo "host-test: the host tools' other tests (gates/analyze needs a modern Mac's Cocoa) are not built here"
fi
exit $fail
