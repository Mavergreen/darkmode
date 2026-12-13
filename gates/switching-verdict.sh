#!/bin/sh
# platform: host-agnostic
# gates/switching-verdict.sh <results-dir> <noise> — the switching run's
# verdict (host; gates/README.md, "The switching run"). Reads
#   results.txt  <start> <n> <app> <key> switch=<f> settle=<s> crash=<0|1>
#                (settle -1: still changing when the run stopped watching), and
#                for each awkward moment <mode> moment-<name> <app> <key> with
#                those of open_light_area=, open_low_contrast_text= (the
#                window with the sheet, dialog or popover still open),
#                base_light_area=, base_low_contrast_text= (the app launched
#                dark, the worst of its windows), switch=
#                (once dismissed), kept= (the typed text) and crash= it has
#   budget.txt   budget <app> <key> <s>, each window's settle under 10.9's
#                own appearance change plus the margin (or budget <s>, one
#                for every window), and live <app> <key> for each window
#                that never settled under it either
#   system.txt   before|after SystemUIServer=<pid> NotificationCenter=<pid> Dock=<pid>
# and prints a FAIL line for each window over the noise, over the budget,
# never settled (unless live) or crashed, for a moment open in dark over the
# corpus bars (light_area 0.05, low_contrast_text 0.10: the apps reference's
# ceiling) and over its app launched dark (plus the noise: a switch is held to
# its launch, never to better), or whose typed text was not kept, and for each system process that
# relaunched. Last line SWITCHING OK / SWITCHING FAIL; exit 1 on FAIL.
set -u
R=$1 noise=$2
fail=0
bad() { echo "FAIL $*"; fail=1; }
[ -s "$R/results.txt" ] || bad "no results"
grep -q '^budget ' "$R/budget.txt" 2>/dev/null || bad "no budget"
if [ -s "$R/results.txt" ] && grep -q '^budget ' "$R/budget.txt" 2>/dev/null; then
    awk -v noise="$noise" '
        function bar(w, f, ceiling,   o, b) {   # open over the ceiling and over launched
            if (!(("open_" f) in v)) return
            o = v["open_" f]; b = (("base_" f) in v) ? v["base_" f] + noise : -1
            if (o <= ceiling + 1e-9 || o <= b + 1e-9) return
            if (b > ceiling) print "FAIL " w " open_" f " " o " over launched " v["base_" f]
            else print "FAIL " w " open_" f " " o
        }
        FILENAME == ARGV[1] {
            if ($1 == "live") live[$2 " " $3] = 1
            else if ($1 == "budget" && NF == 2) all = $2
            else if ($1 == "budget" && NF == 4) own[$2 " " $3] = $4
            next
        }
        {
            w = $1 " " $2 " " $3 " " $4
            split("", v)   # each line its own fields
            for (i = 5; i <= NF; i++) { split($i, kv, "="); v[kv[1]] = kv[2] }
            if (("switch" in v) && v["switch"] > noise + 1e-9) print "FAIL " w " switch " v["switch"]
            if ($1 == "dark") {   # an awkward moment, open: judged by the corpus bars, in dark
                bar(w, "light_area", 0.05); bar(w, "low_contrast_text", 0.10)
            }
            if (("kept" in v) && v["kept"] != 1) print "FAIL " w " text not kept"
            if (("settle" in v) && !(($3 " " $4) in live)) {
                b = (($3 " " $4) in own) ? own[$3 " " $4] : all
                if (v["settle"] < 0) print "FAIL " w " never settled"
                else if (b == "") print "FAIL " w " no budget"
                else if (v["settle"] > b + 1e-9) print "FAIL " w " settle " v["settle"] " over the budget " b
            }
            if (v["crash"] == 1) print "FAIL " w " crash"
        }' "$R/budget.txt" "$R/results.txt" > "$R/verdict.fails"
    [ -s "$R/verdict.fails" ] && { cat "$R/verdict.fails"; fail=1; }
fi
for p in SystemUIServer NotificationCenter Dock; do
    b=$(sed -n "s/^before .*$p=\([0-9]*\).*/\1/p" "$R/system.txt" 2>/dev/null)
    a=$(sed -n "s/^after .*$p=\([0-9]*\).*/\1/p" "$R/system.txt" 2>/dev/null)
    [ -n "$b" ] && [ "$a" = "$b" ] || bad "$p relaunched"
done
[ $fail -eq 0 ] && echo "SWITCHING OK" || echo "SWITCHING FAIL"
exit $fail
