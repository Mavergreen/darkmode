#!/bin/sh
# platform: macOS-only -- runs the payload's tests in a 10.9 Aqua session
# tests/vm-check.sh — build darkmode natively on 10.9 and run every test (MIP switched off:
# /usr/share/mip/disabled). Exits 77 anywhere but 10.9.
case "$(sw_vers -productVersion 2>/dev/null)" in
    10.9|10.9.*) ;;
    *) echo "vm-check: skipped: needs Mac OS X 10.9 (an Aqua session)"; exit 77 ;;
esac
[ ! -f /usr/share/mip/loader.dylib ] || [ -e /usr/share/mip/disabled ] || { echo "vm-check: MIP is switched on: the tests need it off (sudo touch /usr/share/mip/disabled)"; exit 1; }
SRC=$(cd "$(dirname "$0")/.." && pwd)
B=${TMPDIR:-/tmp}/darkmode-check
PATH=/usr/local/mavergreen/bin:$PATH
cd "$SRC" || exit 1
shipyard-cmake --preset x86_64 -B "$B" -DDARKMODE_VERSION="${DARKMODE_EXPECTED_VERSION:-0}" >"$B.configure.log" 2>&1 || { cat "$B.configure.log"; exit 1; }
shipyard-cmake --build "$B" -j 2 >"$B.build.log" 2>&1 || { tail -40 "$B.build.log"; exit 1; }
shipyard-ctest --test-dir "$B" -L 'vm|host' --output-on-failure
