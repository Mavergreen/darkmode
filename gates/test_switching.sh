#!/bin/sh
# gates/test_switching.sh — host test for the switching run's verdict
# (gates/switching-verdict.sh) and gates/analyze --diff, on canned results.
# Last line SWITCHING-TEST OK/FAIL.
set -u
G=$(cd "$(dirname "$0")" && pwd)
V="sh $G/switching-verdict.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/switching.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; [ $# -gt 1 ] && echo "$2" | sed 's/^/    /'; fail=1; }
has() { if echo "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1: no '$3'" "$2"; fi; }
hasnt() { if echo "$2" | grep -qF -- "$3"; then bad "$1: '$3'" "$2"; else ok "$1"; fi; }

# a results dir: results.txt, budget.txt, system.txt
res() {   # dir, then results lines on stdin
    mkdir -p "$1"; cat > "$1/results.txt"
    printf 'budget 3.0\n' > "$1/budget.txt"
    printf 'before SystemUIServer=1 NotificationCenter=2 Dock=3\nafter SystemUIServer=1 NotificationCenter=2 Dock=3\n' > "$1/system.txt"
}
good='from-light 1 textedit Untitled switch=0.0010 settle=1.2 crash=0
from-light 2 textedit Untitled switch=0.0000 settle=0.8 crash=0
from-dark 1 mail Inbox switch=0.0040 settle=2.9 crash=0'
echo "$good" | res "$T/ok"
out=$($V "$T/ok" 0.006); st=$?
[ $st -eq 0 ] && has "all within: OK" "$out" "SWITCHING OK" || bad "all within: exit $st" "$out"

{ echo "$good"; echo 'from-light 3 textedit Untitled switch=0.0200 settle=1.0 crash=0'; } | res "$T/sw"
out=$($V "$T/sw" 0.006); st=$?
has "a switch over the noise" "$out" "FAIL from-light 3 textedit Untitled switch 0.0200"
has "... fails the run" "$out" "SWITCHING FAIL"
[ $st -ne 0 ] && ok "... exit not 0" || bad "exit 0 on a failure"

{ echo "$good"; echo 'from-dark 2 mail Inbox switch=0.0000 settle=4.1 crash=0'; } | res "$T/slow"
has "a settle over the budget" "$($V "$T/slow" 0.006)" "FAIL from-dark 2 mail Inbox settle 4.1 over the budget 3.0"

# a window's own budget (its settle under 10.9's own change) over the global one
{ echo "$good"; echo 'from-dark 2 mail Inbox switch=0.0000 settle=2.5 crash=0'; echo 'from-dark 2 te W switch=0.0000 settle=6.0 crash=0'; } | res "$T/own"
printf 'budget mail Inbox 2.0\nbudget te W 6.5\n' > "$T/own/budget.txt"
out=$($V "$T/own" 0.006)
has "a window over its own budget" "$out" "FAIL from-dark 2 mail Inbox settle 2.5 over the budget 2.0"
hasnt "a late window within its own budget" "$out" "te W"
has "a window with no budget of its own, and no global one" "$out" "FAIL from-light 1 textedit Untitled no budget"
{ echo "$good"; echo 'from-dark 2 mail Inbox switch=0.0000 settle=-1 crash=0'; } | res "$T/never"
has "a window that never settled" "$($V "$T/never" 0.006)" "FAIL from-dark 2 mail Inbox never settled"
echo 'live mail Inbox' >> "$T/never/budget.txt"
out=$($V "$T/never" 0.006)
hasnt "a live window (it never settled under 10.9's own change either): not timed" "$out" "never settled"
has "... and the run passes" "$out" "SWITCHING OK"
{ echo "$good"; echo 'from-dark 2 mail Inbox switch=0.0300 settle=-1 crash=0'; } | res "$T/livesw"
echo 'live mail Inbox' >> "$T/livesw/budget.txt"
has "a live window is still held to the noise" "$($V "$T/livesw" 0.006)" "FAIL from-dark 2 mail Inbox switch 0.0300"

{ echo "$good"; echo 'from-light 1 preview Wave.jpg switch=0.0000 settle=1.0 crash=1'; } | res "$T/crash"
has "a crash" "$($V "$T/crash" 0.006)" "FAIL from-light 1 preview Wave.jpg crash"

echo "$good" | res "$T/dock"
printf 'before SystemUIServer=1 NotificationCenter=2 Dock=3\nafter SystemUIServer=1 NotificationCenter=2 Dock=9\n' > "$T/dock/system.txt"
has "the Dock relaunched" "$($V "$T/dock" 0.006)" "FAIL Dock relaunched"
printf 'before SystemUIServer=1 NotificationCenter=2 Dock=3\nafter SystemUIServer= NotificationCenter=2 Dock=3\n' > "$T/dock/system.txt"
has "SystemUIServer gone" "$($V "$T/dock" 0.006)" "FAIL SystemUIServer relaunched"

: | res "$T/empty"
has "no results at all fails" "$($V "$T/empty" 0.006)" "FAIL no results"
rm "$T/ok/budget.txt"
has "no budget fails" "$($V "$T/ok" 0.006)" "FAIL no budget"

# the awkward moments: "<mode> moment-<name> <app> <key> [open_light_area= open_low_contrast_text=] [switch=] [kept=] crash="
{ echo "$good"
  echo 'dark moment-sheet textedit Untitled open_light_area=0.2000 open_low_contrast_text=0.0100 switch=0.0000 crash=0'
  echo 'dark moment-menu textedit Untitled switch=0.0000 crash=0'
  echo 'light moment-dialog textedit Untitled open_light_area=0.9000 open_low_contrast_text=0.5000 switch=0.0000 crash=0'
  echo 'dark moment-popover calendar Calendar open_light_area=0.0100 open_low_contrast_text=0.3000 switch=0.0000 crash=0'
  echo 'light moment-minimised textedit Untitled switch=0.0400 crash=0'
  echo 'dark moment-typing textedit Untitled open_light_area=0.0000 open_low_contrast_text=0.0000 kept=0 crash=0'; } | res "$T/mom"
out=$($V "$T/mom" 0.006)
has "a sheet open in dark, too light" "$out" "FAIL dark moment-sheet textedit Untitled open_light_area 0.2000"
hasnt "a menu moment has no open scores, judged on switch only" "$out" "moment-menu"
hasnt "open scores are judged only in dark" "$out" "moment-dialog"
has "a popover with low-contrast text" "$out" "FAIL dark moment-popover calendar Calendar open_low_contrast_text 0.3000"
has "a window restored, not like launched" "$out" "FAIL light moment-minimised textedit Untitled switch 0.0400"
has "typing: the text was not kept" "$out" "FAIL dark moment-typing textedit Untitled text not kept"
# held to the app launched dark when that is already over the ceiling, never to better
{ echo "$good"
  echo 'dark moment-typing te W open_light_area=0.0031 open_low_contrast_text=0.1786 base_light_area=0.0031 base_low_contrast_text=0.1930 kept=1 crash=0'
  echo 'dark moment-dialog te W open_light_area=0.0100 open_low_contrast_text=0.2100 base_light_area=0.0031 base_low_contrast_text=0.1930 switch=0.0000 crash=0'
  echo 'dark moment-sheet te W open_light_area=0.0600 open_low_contrast_text=0.0000 base_light_area=0.0031 base_low_contrast_text=0.0100 switch=0.0000 crash=0'; } | res "$T/base"
out=$($V "$T/base" 0.006)
hasnt "open no worse than launched dark" "$out" "moment-typing"
has "open worse than launched dark, by more than the noise" "$out" "FAIL dark moment-dialog te W open_low_contrast_text 0.2100 over launched 0.1930"
has "the ceiling still holds where launched is under it" "$out" "FAIL dark moment-sheet te W open_light_area 0.0600"
hasnt "a moment has no settle to judge" "$out" "never settled"

# analyze --diff: gates/analyze's restore rule between two captures
A=${ANALYZE:-$G/analyze}
"$A" --synth dark "$T/a.png" && "$A" --synth block "$T/b.png" || bad "synth"
has "--diff: a 10x10 block in 100x100 is 1%" "$("$A" --diff "$T/a.png" "$T/b.png")" "0.0100"
has "--diff: the same image is 0" "$("$A" --diff "$T/a.png" "$T/a.png")" "0.0000"
has "--diff: a missing image is 1" "$("$A" --diff "$T/a.png" "$T/none.png" 2>/dev/null)" "1.0000"

has "--score: a dark image, no light area" "$("$A" --score "$T/a.png")" "light_area=0.0000 low_contrast_text=0.0000"
has "--score: a half-white image" "$("$A" --synth half "$T/h.png"; "$A" --score "$T/h.png")" "light_area=0.5000"

# corpus.sh --switching --report: the host half builds results.txt from a run's captures
R=$T/run; S=$R/switching; mkdir -p "$S/ref" "$S/from-light/1" "$S/from-light/2" "$S/from-dark/1" "$S/moments/dark/sheet" "$S/moments/dark/typing"
"$A" --synth block "$S/ref/te.W.dark0.png"; "$A" --synth half "$S/ref/te.W.light0.png"   # the two modes tell apart
"$A" --synth block "$S/from-light/1/te.W.png"     # to dark: like dark0
"$A" --synth half "$S/from-light/2/te.W.png"      # to light: like light0
"$A" --synth half "$S/from-dark/1/te.W.png"       # to light
"$A" --synth block "$S/moments/dark/sheet/te.W.png"; "$A" --synth half "$S/moments/dark/sheet/open.Save.png"
: > "$S/moments/dark/typing/noswitch"; "$A" --synth dark "$S/moments/dark/typing/open.W.png"
printf 'from-light 1 te W 1.0\nfrom-light 2 te W 1.5\nfrom-dark 1 te W 0.9\n' > "$S/settle.txt"
printf 'dark moment-sheet te W\ndark moment-typing te W kept=1\n' > "$S/moments.txt"
printf 'budget 3.0\n' > "$S/budget.txt"; printf 'te\n' > "$S/crash.txt"
printf 'before SystemUIServer=1 NotificationCenter=2 Dock=3\nafter SystemUIServer=1 NotificationCenter=2 Dock=3\n' > "$S/system.txt"
out=$(sh "$G/corpus.sh" --switching --report "$R" 2>&1)
r=$(cat "$S/results.txt" 2>/dev/null)
has "report: switch 1 from light is held to dark0" "$r" "from-light 1 te W switch=0.0000 settle=1.0 crash=1"
has "report: switch 2 from light is held to light0" "$r" "from-light 2 te W switch=0.0000 settle=1.5 crash=1"
has "report: switch 1 from dark is held to light0" "$r" "from-dark 1 te W switch=0.0000 settle=0.9 crash=1"
has "report: a moment's open capture scored, its window against launched" "$r" "dark moment-sheet te W open_light_area=0.5000 open_low_contrast_text=0.0000 base_light_area=0.0100 base_low_contrast_text=0.0000 switch=0.0000 crash=1"
has "report: typing has no switch, keeps kept" "$r" "dark moment-typing te W open_light_area=0.0000 open_low_contrast_text=0.0000 base_light_area=0.0100 base_low_contrast_text=0.0000 kept=1 crash=1"
has "report: the verdict follows" "$out" "SWITCHING FAIL"

[ $fail -eq 0 ] && echo "SWITCHING-TEST OK" || echo "SWITCHING-TEST FAIL"
exit $fail
