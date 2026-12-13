#!/bin/sh
# platform: macOS-only -- reads the plists records writes with plutil and PlistBuddy
# usage: sh gates/test_artifacts_absent.sh   (RECORDS=<records binary>, default proof/records)
# A clone has none of reference/artifacts.list: everything that reads one says
# "regenerate:" and carries on (reference/ARTIFACTS.md).
DIR=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d /tmp/artifacts_absent.XXXXXX)
trap 'rm -rf "$T"' EXIT
fail=0
expect() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1 (got $2, want $3)"; fail=1; fi; }
has() { case "$2" in *"$3"*) echo "ok - $1" ;; *) echo "not ok - $1 (no '$3' in: $2)"; fail=1 ;; esac; }

# -L: a build directory links its sources; the copy must hold files, never links back
cp -RL "$DIR" "$T/d"
C="$T/d"
( cd "$C" && find . -type f | sed 's#^\./##' ) | while IFS= read -r f; do
    while IFS= read -r g; do
        case "$g" in ''|'#'*) continue ;; esac
        case "$f" in $g) rm -f "$C/$f"; break ;; esac
    done < "$DIR/reference/artifacts.list"
done
left=$( cd "$C" && ls gates/reference/macos-*.txt reference/catalogues/*.dark reference/mojave-10.14/apps-macos-*.txt 2>/dev/null )
expect "the copy has no artifacts" "$left" ""

R=${RECORDS:-$DIR/proof/records}
case "$R" in /*) ;; *) R="$DIR/$R" ;; esac

out=$(cd "$C" && "$R" check proof gates/reference/macos-10.14.6.txt --expect-apps gates/corpus 2>&1); st=$?
expect "records check, no catalogue reference: exit 0" "$st" 0
has "records check, no catalogue reference: says how to regenerate" "$out" "regenerate: sh gates/reference.sh"

out=$(cd "$C" && "$R" check proof - --expect-apps gates/corpus 2>&1); st=$?
expect "records check -: exit 0" "$st" 0
has "records check -: says how to regenerate" "$out" "regenerate: sh gates/reference.sh"

out=$(cd "$C" && "$R" check proof - --apps-reference "$T/none.txt" --apps-bars proof/apps-bars.txt 2>&1); st=$?
expect "records check, no apps reference: exit 1 (nothing to hold a proven record to)" "$st" 1
has "records check, no apps reference: says how to regenerate" "$out" "regenerate: sh gates/native.sh"

out=$(cd "$C" && RECORDS="$R" sh proof/test_records.sh 2>&1); st=$?
expect "proof/test_records.sh passes without artifacts" "$st" 0
[ $st = 0 ] || printf '%s\n' "$out" | grep -v '^ok' | sed 's/^/    /'

if [ -f "$DIR/darkmode.dylib" ] && [ "$(sw_vers -productVersion 2>/dev/null | cut -d. -f1-2)" = 10.9 ]; then
    out=$(cd "$C" && rm -rf DarkMode.bundle && sh build/bundle.sh "$R" darkmode.dylib DarkMode.bundle 2>&1); st=$?
    expect "DarkMode.bundle builds without artifacts" "$st" 0
    [ $st = 0 ] || printf '%s\n' "$out" | tail -5 | sed 's/^/    /'
else
    echo "ok - DarkMode.bundle: skipped (10.9 with a built payload only)"
fi

if [ "$(sw_vers -productVersion 2>/dev/null | cut -d. -f1-2)" != 10.9 ]; then
    out=$(cd "$C" && sh gates/check-reference.sh 2>&1); st=$?
    expect "gates/check-reference.sh without a reference: exit 0" "$st" 0
    has "gates/check-reference.sh without a reference: says how to regenerate" "$out" "regenerate: sh gates/reference.sh"
fi

if [ $fail = 0 ]; then echo "TEST_ARTIFACTS_ABSENT OK"; else echo "TEST_ARTIFACTS_ABSENT FAIL"; exit 1; fi
