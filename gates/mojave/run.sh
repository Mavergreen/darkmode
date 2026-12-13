#!/bin/sh
# platform: macOS-only -- runs on Mojave 10.14, the design oracle
# gates/mojave/run.sh [<phase>...] — the unattended part of a Mojave measuring
# run, after gates/mojave/prepare.sh. Phases, in order (default all):
#   catalogue  reference/dump/refdump: the resolved Dark Mode colours
#   reference  gates/reference.sh: every catalogue widget in Aqua and DarkAqua
#   bar        gates/mojave/bar.sh: the menu bar, the Dock, disabled titles
#   native     gates/native.sh: the corpus apps under native Dark Mode
#   pack       everything into ~/Desktop/darkmode-mojave-results-<time>.tar.gz
# Each phase is tried up to TRIES times (default 2); a phase that has passed
# (<out>/<phase>.ok) is not run again, so running this again resumes. Its log
# is <out>/<phase>.log; <out>/status says where it stands. <out> is
# $OUT, default the kit's results/. The Mac stays awake while it runs.
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
D=$(cd "$H/.." && pwd)
K=$(cd "$D/.." && pwd)
OUT=${OUT:-$K/results}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
TRIES=${TRIES:-2}
phases=${*:-catalogue reference bar native pack}
st() { echo "$(date -u +%H:%M:%SZ) $*" | tee -a "$OUT/status"; }
caffeinate -dims -w $$ &
[ -f "$K/prepared.ok" ] || st "warning: prepare.command has not finished here; permissions may be missing"

phase_catalogue() {
    sh "$D/reference/dump/capture.sh" || return 1
    cp "$D"/reference/catalogues/macos-"$(sw_vers -productVersion)".dark "$OUT/catalogue/"
}
phase_reference() {   # the rules Mojave breaks are findings, kept in report.txt; only no values fails
    sh "$H/reference.sh" "$OUT/reference" ||
        echo "reference: Mojave breaks rules: see $OUT/reference/report.txt"
    [ -s "$OUT/reference/values.txt" ]
}
phase_bar() { sh "$H/mojave/bar.sh" "$OUT/bar"; }
phase_native() { sh "$H/native.sh" "$OUT/native"; }
phase_pack() {
    f=$HOME/Desktop/darkmode-mojave-results-$(date -u +%Y%m%dT%H%M%SZ).tar.gz
    # the native run's bins and fixtures are rebuilt at home: leave them out
    (cd "$(dirname "$OUT")" && tar czf "$f" --exclude 'native/bin' --exclude 'native/corpus' "$(basename "$OUT")") || return 1
    st "packed: $f ($(du -h "$f" | cut -f1))"
}

for p in $phases; do
    case $p in catalogue|reference|bar|native|pack) ;; *) st "unknown phase $p"; exit 2 ;; esac
    if [ -f "$OUT/$p.ok" ] && [ $p != pack ]; then st "$p: passed before"; continue; fi
    mkdir -p "$OUT/$p"
    n=1; ok=0
    while [ $n -le "$TRIES" ]; do
        st "$p: try $n"
        if ( phase_$p ) >> "$OUT/$p.log" 2>&1; then ok=1; break; fi
        n=$((n+1))
    done
    if [ $ok -eq 1 ]; then date -u > "$OUT/$p.ok"; st "$p: ok"; else st "$p: FAILED (see $OUT/$p.log)"; fi
done
st "done"
