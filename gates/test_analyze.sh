#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# gates/test_analyze.sh — host test for gates/analyze: builds a results tree
# from synthetic captures and checks each score. Last line ANALYZE OK/FAIL.
set -u
A=${ANALYZE:-gates/analyze}
T=$(mktemp -d "${TMPDIR:-/tmp}/analyze.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
synth() { "$A" --synth "$1" "$2" || { echo "synth $1 failed"; fail=1; }; }
# state dir, window key, light0 light1 dark cases, window size
win() {
    d="$T/R/$1/$2"; mkdir -p "$d"
    printf '%s\t0 0 %s %s\n' "$3" "$7" "$8" >> "$d/windows.txt"
    synth "$4" "$d/$3.light0.png"; synth "$5" "$d/$3.light1.png"; synth "$6" "$d/$3.dark.png"
    : >> "$d/crash.txt"
}
win app dark      w dark dark dark      100 100
win app half      w dark dark half      100 100
win app allowed   w dark dark half      100 100
win app same      w dark dark dark      100 100
win app block     w dark block dark     100 100
win app text30    w dark dark text30    200 100
win app text90    w dark dark text90    200 100
win app crashed   w dark dark dark      100 100
win app lightblk  w dark dark block     100 100
echo "Finder.app.crash" > "$T/R/app/crashed/crash.txt"
printf 'app allowed w 50 0 50 100 the white half, on purpose\n' > "$T/allow.txt"
"$A" "$T/R" "$T/allow.txt" > "$T/out.txt" || { echo "analyze exited $?"; fail=1; }
get() { sed -n "s/^app $1 w .*$2=\([0-9.]*\).*/\1/p" "$T/out.txt"; }
expect() {   # label value op bound
    if awk -v v="$2" -v b="$4" -v op="$3" 'BEGIN { exit !(v != "" && (op == "=" ? v == b : op == "<" ? v < b : v > b)) }'; then
        echo "ok   $1 ($2 $3 $4)"
    else
        echo "FAIL $1 (got '$2', want $3 $4)"; fail=1
    fi
}
expect "all dark: no light area"          "$(get dark light_area)"           = 0.0000
expect "white half: half light"           "$(get half light_area)"           = 0.5000
expect "allowed half: not counted"        "$(get allowed light_area)"        = 0.0000
expect "same light: restored"             "$(get same restore)"              = 0.0000
expect "10x10 block changed: 1%"          "$(get block restore)"             = 0.0100
expect "light text is not light area"     "$(get text90 light_area)"         = 0.0000
expect "a 10x10 white block: 1%, edges too" "$(get lightblk light_area)"      = 0.0100
expect "0.30 text on 0.16: low contrast"  "$(get text30 low_contrast_text)"  \> 0.5
expect "0.90 text on 0.16: legible"       "$(get text90 low_contrast_text)"  \< 0.05
expect "crash report: crash"              "$(get crashed crash)"             = 1
expect "no crash report: no crash"        "$(get dark crash)"                = 0
# the launched-dark pass (dark0, light2, dark2): switch, the worst of the
# switched captures against the same mode's launched one
win2() {   # state: dark0 light2 dark2 cases (light0/light1/dark all dark)
    win app "$1" w dark dark dark 100 100
    d="$T/R/app/$1"; synth "$2" "$d/w.dark0.png"; synth "$3" "$d/w.light2.png"; synth "$4" "$d/w.dark2.png"
}
win2 swsame dark dark dark
win2 swblock dark dark block
"$A" "$T/R" "$T/allow.txt" > "$T/out.txt" || { echo "analyze exited $?"; fail=1; }
expect "switched like launched: switch 0"  "$(get swsame switch)"            = 0.0000
expect "10x10 block in dark2: switch 1%"   "$(get swblock switch)"           = 0.0100
# a state with the pass (pass2.txt) whose window has none of its captures: missing
mkdir -p "$T/R3/app/s"; printf 'w\t0 0 100 100\n' > "$T/R3/app/s/windows.txt"; : > "$T/R3/app/s/crash.txt"; : > "$T/R3/app/s/pass2.txt"
for m in light0 light1 dark; do synth dark "$T/R3/app/s/w.$m.png"; done
"$A" "$T/R3" > /dev/null 2>&1 && { echo "FAIL a window missing its launched-dark captures passes"; fail=1; } || echo "ok   a window missing its launched-dark captures fails"
expect "no launched-dark pass: switch -1"  "$(sed -n 's/^app same w .*switch=\(-*[0-9.]*\).*/\1/p' "$T/out.txt")" = -1
# a 2x capture (200px for a 100pt window): allowances are in points
d="$T/R2/app/half2x"; mkdir -p "$d"
printf 'w\t0 0 100 100\n' > "$d/windows.txt"; : > "$d/crash.txt"
synth dark2x "$d/w.light0.png"; synth dark2x "$d/w.light1.png"; synth half2x "$d/w.dark.png"
printf 'app half2x w 50 0 50 100 the white half, on purpose\n' > "$T/allow2.txt"
v=$("$A" "$T/R2" "$T/allow2.txt" | sed -n 's/.*light_area=\([0-9.]*\).*/\1/p')
expect "2x capture, allowance in points" "$v" = 0.0000

# captures are read as the VM wrote them, whatever profile they are tagged with
synth dark "$T/tagged.png"
sips --embedProfile "/System/Library/ColorSync/Profiles/Generic RGB Profile.icc" "$T/tagged.png" >/dev/null 2>&1 || echo "  (could not tag)"
expect "a tagged capture reads raw (41/255)" "$("$A" --probe "$T/tagged.png" 50 50)" = 0.1608

[ $fail -eq 0 ] && echo "ANALYZE OK" || { cat "$T/out.txt"; echo "ANALYZE FAIL"; }
exit $fail
