#!/bin/sh
# platform: host-agnostic
# gates/test_suite.sh — checks gates/suite.sh, which the test suite (CMakeLists.txt) runs each
# integration suite through. Last line SUITE OK/FAIL.
set -u
T=$(mktemp -d "${TMPDIR:-/tmp}/suite.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
fake() { printf '#!/bin/sh\nprintf "%s"\nexit %s\n' "$2" "$3" > "$T/$1"; chmod +x "$T/$1"; }
run() {   # label want-exit want-output cmd...
    label=$1 want=$2 pat=$3; shift 3
    out=$("$@" 2>&1); st=$?
    if [ $st -ne $want ]; then echo "FAIL $label: exit $st, want $want"; echo "$out" | sed 's/^/    /'; fail=1; return; fi
    if [ "$out" != "$pat" ]; then echo "FAIL $label: printed '$out', want '$pat'"; fail=1; return; fi
    echo "ok   $label"
}
fake green 'a ok\\nb ok\\nX OK\\n' 0
fake red 'a ok\\nb FAIL\\nX FAIL\\n' 1
fake redzero 'a ok\\nb FAIL\\nX FAIL\\n' 0
fake crash 'a ok\\n' 139
run "a green suite: its last line, exit 0" 0 "X OK" sh gates/suite.sh "$T/green"
run "a red suite: its failures and last line, exit 1" 1 "b FAIL
X FAIL" sh gates/suite.sh "$T/red"
run "a suite that says FAIL but exits 0 still fails" 1 "b FAIL
X FAIL" sh gates/suite.sh "$T/redzero"
run "a suite that dies fails, with its status" 1 "a ok
exit 139" sh gates/suite.sh "$T/crash"
[ $fail -eq 0 ] && echo "SUITE OK" || echo "SUITE FAIL"
exit $fail
