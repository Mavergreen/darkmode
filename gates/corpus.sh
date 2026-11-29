#!/bin/sh
# gates/corpus.sh — run the corpus of challenging apps on the 10.9 VM and
# ratchet their fault scores (host).
#   sh gates/corpus.sh [--accept | --accept-worse <app> <reason>] [--probe] (--all | <app>...)
#   sh gates/corpus.sh --dry-run (--all | <app>...)   the step plans, no VM
#   ... --generic <bundle-id>: also an app with no corpus file, driven by
#   corpus/generic.corpus.in as generic-<bundle-id> (a missing capture there
#   is reported, not a failure)
#   sh gates/corpus.sh --report <results-dir> [<app>...] the host half again
# <app> is gates/corpus/<app>.corpus (format: gates/vm/steps.sh). Needs our
# turn on the VM: MIP installed and switched on, else exit 3 with the VM
# untouched. On the VM: every fixture's teardown and rm -rf /tmp/dmgate first
# (a cut-off run leaves nothing behind for long), then this tree's payload
# built and installed, coverage on, fixtures set up, each app run
# (gates/vm/run-app.sh), and everything torn down again, even on failure.
# --probe: each state's view tree too, taken while dark
# (gates/vm/probe.sh): <out>/<app>/<state>/viewtree.txt.
# On the host: gates/analyze -> <out>/scores.txt, WIDGET <name> for each
# widget the apps drew that the catalogue lacks, then gates/ratchet.sh
# against the baseline's lines for these apps.
# Env: VM (default mavericks), OUT (default $TMPDIR/gates/corpus-<time>),
#      CORPUS_DIR (default gates/corpus), BASELINE (default $CORPUS_DIR/baseline.txt).
set -u
G=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$G/.." && pwd)
CORPUS_DIR=${CORPUS_DIR:-$G/corpus}
BASELINE=${BASELINE:-$CORPUS_DIR/baseline.txt}
VM=${VM:-mavericks}
usage() { sed -n '3,8p' "$0" | sed 's/^# //' >&2; exit 2; }

mode=check dry=0 report= worse_app= worse_reason= apps= probe= generic=
while [ $# -gt 0 ]; do
    case $1 in
        --accept) mode=accept ;;
        --accept-worse) [ $# -ge 3 ] || usage; mode=accept-worse worse_app=$2 worse_reason=$3; shift 2 ;;
        --dry-run) dry=1 ;;
        --probe) probe=probe ;;
        --report) [ $# -ge 2 ] || usage; report=$2; shift ;;
        --generic) [ $# -ge 2 ] || usage
                   case $2 in ''|*[!A-Za-z0-9.-]*) usage ;; esac
                   generic="$generic $2"; apps="$apps generic-$2"; shift ;;
        --all) for f in "$CORPUS_DIR"/*.corpus; do [ -f "$f" ] && apps="$apps $(basename "$f" .corpus)"; done ;;
        -*) usage ;;
        *) apps="$apps $1" ;;
    esac
    shift
done

# widget names the catalogue covers: its "widgets:" comment
catalogued() { sed -n 's#^ */\* widgets: \(.*\) \*/#\1#p' "$G/catalogue.m"; }

host_half() {   # results-dir [apps]: the apps asked for, so one with no results is MISSING
    R=$1 runapps=${2:-}
    [ -n "$runapps" ] || for d in "$R"/*/; do [ -d "$d" ] && runapps="$runapps $(basename "$d")"; done
    make -s -C "$SRC" gates/analyze >/dev/null || return 1
    allow=; [ -f "$CORPUS_DIR/allow.txt" ] && allow=$CORPUS_DIR/allow.txt
    "$G/analyze" "$R" $allow > "$R/scores.txt" || return 1
    known=" $(catalogued | tr '\n' ' ') "
    for p in "$R"/*/widgets/*.png; do
        [ -f "$p" ] || continue
        w=$(basename "$p" .png); w=${w%-*}
        case $known in *" $w "*) ;; *) echo "WIDGET $w" ;; esac
    done | sort -u
    [ -f "$BASELINE" ] || { [ $mode = check ] && BASELINE=/dev/null || : > "$BASELINE"; }   # check never writes
    sub=$R/baseline.run.txt rest=$R/baseline.rest.txt runs=$R/scores.run.txt
    : > "$sub"; : > "$rest"; : > "$runs"
    # a report may hold other apps' scores: only the apps asked for count
    while read -r a more; do
        case " $runapps " in *" $a "*) echo "$a $more" >> "$runs" ;; esac
    done < "$R/scores.txt"
    grep -v '^#' "$BASELINE" | while read -r a more; do
        [ -n "$a" ] || continue
        case " $runapps " in *" $a "*) echo "$a $more" >> "$sub" ;; *) echo "$a $more" >> "$rest" ;; esac
    done
    case $mode in
        check) sh "$G/ratchet.sh" check "$runs" "$sub" ;;
        accept)
            sh "$G/ratchet.sh" accept "$runs" "$sub" || return 1
            { grep '^#' "$BASELINE"; sort "$rest" "$sub"; } > "$BASELINE.new" && mv "$BASELINE.new" "$BASELINE" ;;
        accept-worse)
            case " $runapps " in *" $worse_app "*) ;; *) echo "corpus: $worse_app was not in this run" >&2; return 1 ;; esac
            sh "$G/ratchet.sh" accept-worse "$worse_app" "$worse_reason" "$runs" "$BASELINE" || return 1
            # the run's other apps are still held to the baseline
            grep -v "^$worse_app " "$runs" > "$R/scores.others.txt"
            grep -v "^$worse_app " "$sub" > "$R/baseline.others.txt"
            sh "$G/ratchet.sh" check "$R/scores.others.txt" "$R/baseline.others.txt" ;;
    esac
}

if [ -n "$report" ]; then host_half "$report" "$apps"; exit $?; fi
[ -n "$apps" ] || usage

# --generic: the corpus as it is, plus generic-<bundle-id>.corpus for each,
# in a copy (the baseline stays where it was)
if [ -n "$generic" ]; then
    GEN=$(mktemp -d "${TMPDIR:-/tmp}/corpus-generic.XXXXXX") || exit 1
    trap 'rm -rf "$GEN"' EXIT
    (cd "$CORPUS_DIR" && tar cf - .) | (cd "$GEN" && tar xf -) || exit 1
    for b in $generic; do sed "s/@APP@/$b/" "$CORPUS_DIR/generic.corpus.in" > "$GEN/generic-$b.corpus"; done
    CORPUS_DIR=$GEN
fi

# every corpus file must parse before anything else happens
fixtures=
for a in $apps; do
    plan=$(sh "$G/vm/steps.sh" plan "$CORPUS_DIR/$a.corpus") || exit 1
    if [ $dry -eq 1 ]; then echo "== $a"; echo "$plan"; continue; fi
    for f in $(echo "$plan" | sed -n 's/^FIXTURE //p'); do case " $fixtures " in *" $f "*) ;; *) fixtures="$fixtures $f" ;; esac; done
done
[ $dry -eq 1 ] && exit 0

# our turn? (before anything else touches the VM)
ssh "$VM" sh -s -- mip-turn <<'REMOTE'
[ -f /usr/share/mip/loader.dylib ] || { echo "corpus: MIP is not installed on the VM" >&2; exit 3; }
[ ! -e /usr/share/mip/disabled ] || { echo "corpus: MIP is switched off (/usr/share/mip/disabled); is it our turn?" >&2; exit 3; }
REMOTE
st=$?
[ $st -eq 3 ] && exit 3
[ $st -eq 0 ] || { echo "corpus: VM $VM unreachable (ssh exit $st)" >&2; exit 4; }

# Everything a run may leave on the VM: fixtures, our crasher, the coverage
# flag and what it made apps write, dark mode, /tmp/dmgate. Before every run
# (a cut-off run's session may never have reached its own cleanup) and,
# best effort, after a failed one.
leftovers() {
    for f in "$CORPUS_DIR"/fixtures/*.teardown.sh; do
        [ -f "$f" ] && ssh "$VM" sh -s -- teardown "$(basename "$f" .teardown.sh)" < "$f"
    done
    ssh "$VM" sh -s -- leftovers <<'REMOTE'
pkill -9 -x dmgate-Crasher 2>/dev/null
sudo -n rm -f "/Library/Application Support/DarkMode/coverage" /usr/share/mip/dmgate-vt-*.dylib
"/Library/Application Support/DarkMode/darkmode" light >/dev/null 2>&1
T=$(getconf DARWIN_USER_TEMP_DIR)
rm -f "$T"/dm-coverage-*.log "$T"/*/dm-coverage-*.log
rm -rf "$T"/dm-widgets "$T"/*/dm-widgets
rm -f "$T"/viewtree-*.txt "$T"/*/viewtree-*.txt
rm -rf /tmp/dmgate
exit 0
REMOTE
}
failed() { echo "corpus: $1" >&2; leftovers >/dev/null 2>&1; exit 1; }
leftovers

OUT=${OUT:-${TMPDIR:-/tmp}/gates/corpus-$(date +%Y%m%d-%H%M%S)}
mkdir -p "$OUT"
(cd "$SRC" && git ls-files -co --exclude-standard -z | COPYFILE_DISABLE=1 tar --format ustar --no-xattrs --null -T - -cf -) |
    ssh "$VM" 'mkdir -p /tmp/dmgate/src && tar xf - -C /tmp/dmgate/src' || failed "upload failed"
(cd "$CORPUS_DIR" && COPYFILE_DISABLE=1 tar --format ustar --no-xattrs -cf - .) |
    ssh "$VM" 'mkdir -p /tmp/dmgate/corpus && tar xf - -C /tmp/dmgate/corpus' || failed "upload failed"

ssh "$VM" sh -s -- session "'$apps'" "'$fixtures'" "'$probe'" <<'REMOTE'
set -u
shift   # the step name, "session"
apps=$1 fixtures=$2 probe=$3
G=/tmp/dmgate
DM="/Library/Application Support/DarkMode/darkmode"
COV="/Library/Application Support/DarkMode/coverage"
finish() {   # all but the results, which the host fetches and then removes
    for f in $G/corpus/fixtures/*.teardown.sh; do [ -f "$f" ] && sh "$f"; done
    sudo -n rm -f "$COV" /usr/share/mip/dmgate-vt-*.dylib; "$DM" light >/dev/null 2>&1
    T=$(getconf DARWIN_USER_TEMP_DIR)
    rm -f "$T"/dm-coverage-*.log "$T"/*/dm-coverage-*.log
    rm -rf "$T"/dm-widgets "$T"/*/dm-widgets "$G/src" "$G/corpus" "$G/winlist" "$G/build.log"
}
trap finish EXIT; trap 'exit 1' HUP INT TERM
cd $G/src || exit 1
make -s darkmode.dylib DarkMode.bundle > $G/build.log 2>&1 || { cat $G/build.log >&2; exit 1; }
PROBE=
if [ -n "$probe" ]; then
    cc -O2 -framework CoreFoundation -o $G/viewtree-post gates/vm/viewtree-post.c || exit 1
    PROBE="sh $G/src/gates/vm/probe.sh"
fi
export PROBE
cc -O2 -framework Foundation -framework ApplicationServices -o $G/winlist gates/vm/winlist.m || exit 1
sudo -n rm -rf /usr/share/mip/Bundles/DarkMode.bundle && sudo -n cp -R DarkMode.bundle /usr/share/mip/Bundles/ || exit 1
sudo -n touch "$COV"
for f in $fixtures; do sh $G/corpus/fixtures/$f.setup.sh || { echo "corpus: fixture $f: setup failed" >&2; exit 1; }; done
for a in $apps; do WINLIST=$G/winlist sh gates/vm/run-app.sh $G/corpus/$a.corpus $G/out/$a < /dev/null; done
REMOTE
st=$?
[ $st -eq 0 ] || failed "the VM run failed or was cut off (exit $st); cleaned up what could be reached"
ssh "$VM" 'cd /tmp/dmgate/out && tar cf - .' < /dev/null | (cd "$OUT" && tar xf -) || failed "download failed"
leftovers >/dev/null
echo "corpus: results in $OUT"
host_half "$OUT" "$apps"
