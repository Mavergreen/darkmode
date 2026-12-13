#!/bin/sh
# platform: host-agnostic
# gates/ratchet.sh — the corpus ratchet (POSIX sh + awk; host or VM).
#   ratchet.sh check <scores> [baseline]
#       exit 1 when a window scores worse than its baseline line by more than
#       the noise in any fault, crash goes 0 -> 1, or a baseline window is
#       missing. Prints WORSE <app> <state> <key> <fault> <old>-><new>,
#       MISSING <app> <state> <key>, and (not failures) NEW <app> <state> <key>
#       and BETTER <app> <state> <key> <fault> <old>-><new> for one better by
#       more than the noise, and NEWFIELD <app> <state> <key> <fault> for a
#       fault the baseline line lacks (or has as -1) and the run measured.
#       A fault scored -1 was not measured: never worse, the old value kept.
#       The noise: RATCHET_NOISE, default 0.006 (live content moves a window's
#       scores by up to about that from run to run).
#   ratchet.sh accept <scores> [baseline]
#       per fault the lower of old and new; new windows added. Refused when
#       check fails.
#   ratchet.sh accept-worse <app> <reason> <scores> [baseline]
#       that app's lines replaced by its new scores, and the reason recorded.
# Scores and baseline lines are gates/analyze output; baseline # lines are kept.
set -u
DIR=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: $0 check|accept <scores> [baseline] | accept-worse <app> <reason> <scores> [baseline]" >&2; exit 2; }
[ $# -ge 1 ] || usage
cmd=$1; shift

# compare: prints the verdict lines; with merge=1 also the merged baseline
# (lines prefixed "=") for accept.
compare() {   # scores baseline merge
    awk -v merge="$3" -v noise="${RATCHET_NOISE:-0.006}" '
    function key(   ) { return $1 " " $2 " " $3 }
    function val(f, i,   n, kv) { for (n = 4; n <= NF; n++) { split($n, kv, "="); if (kv[1] == f) return kv[2] } return "" }
    BEGIN { nf = split("light_area low_contrast_text restore switch crash", F, " ") }
    FILENAME == ARGV[1] { if ($0 ~ /^#/ || NF < 4) next; k = key(); S[k] = $0; for (i = 1; i <= nf; i++) SV[k, F[i]] = val(F[i]); next }
    {
        if ($0 ~ /^#/ || NF < 4) { if (merge) print "=" $0; next }
        k = key(); seen[k] = 1
        if (!(k in S)) { print "MISSING " k; bad = 1; if (merge) print "=" $0; next }
        line = k
        for (i = 1; i <= nf; i++) {
            f = F[i]; o = val(f); n = SV[k, f]
            if (o == "" || o == -1) {   # the baseline never measured it
                if (n == "") continue
                if (n != -1) print "NEWFIELD " k " " f
                line = line " " f "=" n; continue
            }
            if (n == "" || n == -1) { line = line " " f "=" o; continue }   # not measured this run
            if (f == "crash") { if (o == 0 && n == 1) { print "WORSE " k " crash 0->1"; bad = 1 } }
            else if (n - o > noise + 1e-9) { print "WORSE " k " " f " " o "->" n; bad = 1 }
            else if (o - n > noise + 1e-9) print "BETTER " k " " f " " o "->" n
            m = (n + 0 < o + 0) ? n : o
            line = line " " f "=" m
        }
        if (merge) print "=" line
    }
    END {
        for (k in S) if (!(k in seen)) { print "NEW " k; if (merge) print "=" S[k] }
        exit bad
    }' "$1" "$2"   # files told apart by name: an empty scores file must not read as the baseline
}

case $cmd in
check)
    [ $# -ge 1 ] || usage
    scores=$1; baseline=${2:-$DIR/corpus/baseline.txt}
    compare "$scores" "$baseline" 0 ;;
accept)
    [ $# -ge 1 ] || usage
    scores=$1; baseline=${2:-$DIR/corpus/baseline.txt}
    out=$(compare "$scores" "$baseline" 1); st=$?
    echo "$out" | grep -v '^='
    [ $st -eq 0 ] || { echo "accept: refused, the run is worse than the baseline (use accept-worse <app> <reason>)" >&2; exit 1; }
    { echo "$out" | sed -n 's/^=#/#/p'; echo "$out" | grep '^=' | grep -v '^=#' | sed 's/^=//' | sort; } > "$baseline.new" &&
        mv "$baseline.new" "$baseline" ;;
accept-worse)
    [ $# -ge 3 ] || usage
    app=$1 reason=$2 scores=$3; baseline=${4:-$DIR/corpus/baseline.txt}
    grep -q "^$app " "$scores" || { echo "accept-worse: no scores for $app in $scores" >&2; exit 1; }
    { grep '^#' "$baseline"
      echo "# accepted worse $(date +%Y-%m-%d) $app: $reason"
      { grep -v '^#' "$baseline" | grep -v "^$app "; grep "^$app " "$scores"; } | grep . | sort; } > "$baseline.new" &&
        mv "$baseline.new" "$baseline" ;;
*) usage ;;
esac
