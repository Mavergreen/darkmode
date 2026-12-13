#!/bin/sh
# platform: host-agnostic
# gates/test_ratchet.sh — checks gates/ratchet.sh on small score files.
# Last line RATCHET OK/FAIL.
set -u
R="sh gates/ratchet.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/ratchet.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
line() { echo "$1 $2 $3 light_area=$4 low_contrast_text=$5 restore=$6 crash=$7"; }
base() {
    { echo "# corpus baseline"
      line Finder browse w1 0.1000 0.2000 0.0000 0
      line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/base.txt"
}
run() {   # label want-exit want-pattern-or-empty cmd...
    label=$1 want=$2 pat=$3; shift 3
    out=$("$@" 2>&1); st=$?
    if [ $st -ne $want ]; then echo "FAIL $label: exit $st, want $want"; echo "$out" | sed 's/^/    /'; fail=1; return; fi
    if [ -n "$pat" ] && ! echo "$out" | grep -q "$pat"; then echo "FAIL $label: no '$pat' in output"; echo "$out" | sed 's/^/    /'; fail=1; return; fi
    echo "ok   $label"
}
has() { if grep -q "$2" "$3"; then echo "ok   $1"; else echo "FAIL $1: no '$2' in $3"; sed 's/^/    /' "$3"; fail=1; fi; }
hasnt() { if grep -q "$2" "$3"; then echo "FAIL $1: '$2' in $3"; fail=1; else echo "ok   $1"; fi; }

base; { line Finder browse w1 0.1000 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s.txt"
run "equal scores pass" 0 "" $R check "$T/s.txt" "$T/base.txt"

{ line Finder browse w1 0.1100 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s.txt"
run "a fault 0.01 worse fails" 1 "WORSE Finder browse w1 light_area 0.1000->0.1100" $R check "$T/s.txt" "$T/base.txt"

{ line Finder browse w1 0.1055 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s.txt"
run "within the noise (0.006) passes" 0 "" $R check "$T/s.txt" "$T/base.txt"
run "a narrower RATCHET_NOISE catches it" 1 "WORSE Finder browse w1 light_area 0.1000->0.1055" env RATCHET_NOISE=0.002 $R check "$T/s.txt" "$T/base.txt"

{ line Finder browse w1 0.1070 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s.txt"
run "just past the noise fails" 1 "WORSE Finder browse w1 light_area 0.1000->0.1070" $R check "$T/s.txt" "$T/base.txt"

{ line Finder browse w1 0.1000 0.2000 0.0000 1; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s.txt"
run "a new crash fails" 1 "WORSE Finder browse w1 crash 0->1" $R check "$T/s.txt" "$T/base.txt"

{ line Finder browse w1 0.0900 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s.txt"
run "0.01 better passes" 0 "" $R check "$T/s.txt" "$T/base.txt"
run "an improvement is reported" 0 "BETTER Finder browse w1 light_area 0.1000->0.0900" $R check "$T/s.txt" "$T/base.txt"
{ line Finder browse w1 0.0960 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; } > "$T/s2.txt"
out=$($R check "$T/s2.txt" "$T/base.txt" 2>&1)
echo "$out" | grep -q BETTER && { echo "FAIL an improvement within the noise is reported"; fail=1; } || echo "ok   an improvement within the noise is not reported"
run "accept the better run" 0 "" $R accept "$T/s.txt" "$T/base.txt"
has "accept lowered it" "^Finder browse w1 light_area=0.0900 low_contrast_text=0.2000" "$T/base.txt"
has "accept kept comments" "^# corpus baseline" "$T/base.txt"

base; line Finder browse w1 0.1000 0.2000 0.0000 0 > "$T/s.txt"
run "a baseline window missing fails" 1 "MISSING TextEdit new w1" $R check "$T/s.txt" "$T/base.txt"

base; : > "$T/s.txt"
run "no scores at all fails" 1 "MISSING Finder browse w1" $R check "$T/s.txt" "$T/base.txt"
run "accept refuses no scores" 1 "MISSING" $R accept "$T/s.txt" "$T/base.txt"

base; { line Finder browse w1 0.1000 0.2000 0.0000 0; line TextEdit new w1 0.0500 0.0000 0.0000 0; line Mail inbox w1 0.3000 0.0000 0.0000 0; } > "$T/s.txt"
run "a new window passes, reported" 0 "NEW Mail inbox w1" $R check "$T/s.txt" "$T/base.txt"
run "accept adds it" 0 "" $R accept "$T/s.txt" "$T/base.txt"
has "new window in baseline" "^Mail inbox w1 light_area=0.3000" "$T/base.txt"

base; { line Finder browse w1 0.2000 0.2000 0.0000 0; line TextEdit new w1 0.0900 0.0000 0.0000 0; } > "$T/s.txt"
run "accept refuses a worse run" 1 "WORSE" $R accept "$T/s.txt" "$T/base.txt"
has "refused accept left it" "^Finder browse w1 light_area=0.1000" "$T/base.txt"
run "accept-worse for one app" 0 "" $R accept-worse Finder "sidebar redraw, see QUEUE" "$T/s.txt" "$T/base.txt"
has "that app raised" "^Finder browse w1 light_area=0.2000" "$T/base.txt"
has "other app untouched" "^TextEdit new w1 light_area=0.0500" "$T/base.txt"
has "reason recorded" "^# accepted worse [0-9-]* Finder: sidebar redraw, see QUEUE" "$T/base.txt"
hasnt "no old Finder line left" "^Finder browse w1 light_area=0.1000" "$T/base.txt"

# switch: a fault like the others; a baseline without it gains it
lsw() { echo "$1 $2 $3 light_area=0.1000 low_contrast_text=0.0000 restore=0.0000 switch=$4 crash=0"; }
lsw Finder browse w1 0.0000 > "$T/swbase.txt"
lsw Finder browse w1 0.0200 > "$T/s.txt"
run "switch 0.02 worse fails" 1 "WORSE Finder browse w1 switch 0.0000->0.0200" $R check "$T/s.txt" "$T/swbase.txt"
lsw Finder browse w1 -1 > "$T/s.txt"
run "switch -1 (not measured) is never worse" 0 "" $R check "$T/s.txt" "$T/swbase.txt"
line Finder browse w1 0.1000 0.0000 0.0000 0 > "$T/oldbase.txt"
lsw Finder browse w1 0.0300 > "$T/s.txt"
run "a baseline without switch: NEWFIELD, passes" 0 "NEWFIELD Finder browse w1 switch" $R check "$T/s.txt" "$T/oldbase.txt"
run "accept adds the field" 0 "" $R accept "$T/s.txt" "$T/oldbase.txt"
has "accepted switch" "^Finder browse w1 .*switch=0.0300 crash=0" "$T/oldbase.txt"
line Finder browse w1 0.1000 0.0000 0.0000 0 > "$T/oldbase.txt"
line Finder browse w1 0.1000 0.0000 0.0000 0 > "$T/s.txt"
run "neither has switch: passes" 0 "" $R accept "$T/s.txt" "$T/oldbase.txt"
hasnt "no switch invented" "switch" "$T/oldbase.txt"

[ $fail -eq 0 ] && echo "RATCHET OK" || echo "RATCHET FAIL"
exit $fail
