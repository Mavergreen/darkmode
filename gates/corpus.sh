#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# gates/corpus.sh — run the corpus of challenging apps on the 10.9 VM and
# ratchet their fault scores (host).
#   sh gates/corpus.sh [--accept | --accept-worse <app> <reason>] [--probe] (--all | <app>...)
#   sh gates/corpus.sh --dry-run (--all | <app>...)   the step plans, no VM
#   sh gates/corpus.sh --switching [<app>...]   the switching run instead: every
#   corpus app (but crashdialog) open at once and switched again and again
#   (gates/vm/switching-vm.sh, gates/switching-verdict.sh); SWITCHES, CAP,
#   MARGIN, TRIES, KEEP and MOMENTS pass through to the VM half
#   ... --generic <bundle-id>: also an app with no corpus file, driven by
#   corpus/generic.corpus.in as generic-<bundle-id> (a missing capture there
#   is reported, not a failure)
#   sh gates/corpus.sh --report <results-dir> [<app>...] the host half again
#   sh gates/corpus.sh --native <out-dir> [<app>...]   on a 10.14+ Mac, no VM:
#   the corpus under the system's own Dark Mode, scored into the apps
#   reference (gates/native.sh)
# <app> is gates/corpus/<app>.corpus (format: gates/vm/steps.sh). Needs our
# turn on the VM: MIP installed and switched on, else exit 3 with the VM
# untouched. On the VM: every fixture's teardown and rm -rf /tmp/dmgate first
# (a cut-off run leaves nothing behind for long), then this tree's payload
# built and installed (SystemUIServer, Notification Center and the Dock
# restarted to load it), coverage on, fixtures set up, each app run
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

[ "${1:-}" = --native ] && { shift; exec sh "$G/native.sh" "$@"; }
mode=check dry=0 report= worse_app= worse_reason= apps= probe= generic= switching=
while [ $# -gt 0 ]; do
    case $1 in
        --accept) mode=accept ;;
        --accept-worse) [ $# -ge 3 ] || usage; mode=accept-worse worse_app=$2 worse_reason=$3; shift 2 ;;
        --dry-run) dry=1 ;;
        --probe) probe=probe ;;
        --switching) switching=1 ;;
        --report) [ $# -ge 2 ] || usage; report=$2; shift ;;
        --generic) [ $# -ge 2 ] || usage
                   case $2 in ''|*[!A-Za-z0-9._-]*) usage ;; esac
                   generic="$generic $2"; apps="$apps generic-$2"; shift ;;
        --all) for f in "$CORPUS_DIR"/*.corpus; do [ -f "$f" ] && apps="$apps $(basename "$f" .corpus)"; done ;;
        -*) usage ;;
        *) apps="$apps $1" ;;
    esac
    shift
done

# widget names the catalogue covers: its "widgets:" comment
catalogued() { sed -n 's#^ */\* widgets: \(.*\) \*/#\1#p' "$G/catalogue.m"; }

# gates/analyze, the host's scorer: built beside its source when missing or older, as native.sh builds it
host_analyze() { [ "$G/analyze" -nt "$G/analyze.m" ] || cc -O2 -Wall -fno-objc-arc -Wno-deprecated-declarations -framework Cocoa -o "$G/analyze" "$G/analyze.m"; }

host_half() {   # results-dir [apps]: the apps asked for, so one with no results is MISSING
    R=$1 runapps=${2:-}
    [ -n "$runapps" ] || for d in "$R"/*/; do [ -d "$d" ] && runapps="$runapps $(basename "$d")"; done
    host_analyze || return 1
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

# the switching run's host half: each settled capture against its app's
# launched capture in that mode, then the verdict
switching_half() {   # results-dir
    S=$1/switching
    host_analyze || return 1
    # a capture against its reference, leaving out the regions allow.txt
    # gives the window for state "switching" (live content: Activity
    # Monitor's process list), placed by its width in windows.txt
    swdiff() {   # capture ref app key
        w=$(awk -F'\t' -v a="$3" -v k="$4" '$1 == a && $2 == k { split($3, g, " "); print g[3]; exit }' "$S/windows.txt" 2>/dev/null)
        if [ -f "$CORPUS_DIR/allow.txt" ] && [ -n "$w" ]; then
            "$G/analyze" --diff "$1" "$2" "$CORPUS_DIR/allow.txt" "$3" switching "$4" "$w"
        else "$G/analyze" --diff "$1" "$2"; fi
    }
    : > "$S/results.txt"
    while read -r start n app key settle; do
        case $start.$((n % 2)) in from-light.1|from-dark.0) m=dark ;; *) m=light ;; esac
        sw=$(swdiff "$S/$start/$n/$app.$key.png" "$S/ref/$app.$key.${m}0.png" "$app" "$key")
        grep -qx "$app" "$S/crash.txt" 2>/dev/null && c=1 || c=0
        echo "$start $n $app $key switch=$sw settle=$settle crash=$c" >> "$S/results.txt"
    done < "$S/settle.txt"
    [ -f "$S/moments.txt" ] || : > "$S/moments.txt"
    # the awkward moments: what was open, scored as a dark capture is (the
    # worst of its captures), against the app launched dark: its windows,
    # and what the light moment opened in dark before its switch (was.*:
    # launched, an open thing is held to how it opens in dark, never to
    # better); and the window once dismissed against launched
    while read -r m name app key kept; do
        d=$S/moments/$m/${name#moment-}
        f=$(for o in "$d"/open.*.png; do [ -f "$o" ] && "$G/analyze" --score "$o"; done |
            awk '{ for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[2] > w[kv[1]]) w[kv[1]] = kv[2]; seen = 1 } }
                 END { if (seen) printf "open_light_area=%.4f open_low_contrast_text=%.4f ", w["light_area"], w["low_contrast_text"] }')
        [ $m = dark ] && o=light || o=dark
        [ -n "$f" ] && f="$f$(for r in "$S/ref/$app".*.${m}0.png "$S/moments/$o/${name#moment-}"/was.*.png; do [ -f "$r" ] && "$G/analyze" --score "$r"; done |
            awk '{ for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[2] > w[kv[1]]) w[kv[1]] = kv[2]; seen = 1 } }
                 END { if (seen) printf "base_light_area=%.4f base_low_contrast_text=%.4f ", w["light_area"], w["low_contrast_text"] }')"
        [ -f "$d/noswitch" ] || f="${f}switch=$(swdiff "$d/$app.$key.png" "$S/ref/$app.$key.${m}0.png" "$app" "$key") "
        grep -qx "$app" "$S/crash.txt" 2>/dev/null && c=1 || c=0
        echo "$m $name $app $key $f${kept:+$kept }crash=$c" >> "$S/results.txt"
    done < "$S/moments.txt"   # (an empty one when the run had none)
    sh "$G/switching-verdict.sh" "$S" "${RATCHET_NOISE:-0.006}"
}

if [ -n "$report" ]; then
    if [ -n "$switching" ]; then switching_half "$report"; else host_half "$report" "$apps"; fi
    exit $?
fi
if [ -n "$switching" ] && [ -z "$apps" ]; then
    for f in "$CORPUS_DIR"/*.corpus; do
        a=$(basename "$f" .corpus); [ "$a" = crashdialog ] || apps="$apps $a"
    done
fi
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
# the coverage flag's directory, when a run made it (its marker says so)
[ ! -e "/Library/Application Support/DarkMode/.made-by-corpus" ] || sudo -n rm -rf "/Library/Application Support/DarkMode"
# light: what `darkmode light` writes (the run's own darkmode may not be built yet, or any more)
defaults delete -g AppleInterfaceStyle 2>/dev/null; defaults delete -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null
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
# --no-xattrs where this tar has it (bsdtar 3 adds xattrs to the archive);
# 10.9's bsdtar 2.8.3 refuses it, and COPYFILE_DISABLE alone keeps it clean
NOX=; tar --no-xattrs -cf - -T /dev/null >/dev/null 2>&1 && NOX=--no-xattrs
(cd "$SRC" && git ls-files -co --exclude-standard -z | COPYFILE_DISABLE=1 tar --format ustar $NOX --null -T - -cf -) |
    ssh "$VM" 'mkdir -p /tmp/dmgate/src && tar xf - -C /tmp/dmgate/src' || failed "upload failed"
(cd "$CORPUS_DIR" && COPYFILE_DISABLE=1 tar --format ustar $NOX -cf - .) |
    ssh "$VM" 'mkdir -p /tmp/dmgate/corpus && tar xf - -C /tmp/dmgate/corpus' || failed "upload failed"

ssh "$VM" sh -s -- session "'$apps'" "'$fixtures'" "'$probe'" "'$switching'" "'${SWITCHES:-12} ${CAP:-30} ${MARGIN:-1.5} ${TRIES:-3} ${KEEP:-0}'" "'${MOMENTS-default}'" <<'REMOTE'
set -u
shift   # the step name, "session"
apps=$1 fixtures=$2 probe=$3 switching=$4
[ "$6" = default ] || { MOMENTS=$6; export MOMENTS; }
set -- $5; SWITCHES=$1 CAP=$2 MARGIN=$3 TRIES=$4 KEEP=$5; export SWITCHES CAP MARGIN TRIES KEEP
G=/tmp/dmgate
# this tree's darkmode, built beside the bundle: the switch the payload follows
DM=$G/build/darkmode; export DM
COV="/Library/Application Support/DarkMode/coverage"
# its directory: the dev install's, absent after a package install; made here (root's, 755) only when
# missing, marked so that this run or a later one's leftovers removes it
COVDIR=$(dirname "$COV")
finish() {   # all but the results, which the host fetches and then removes
    for f in $G/corpus/fixtures/*.teardown.sh; do [ -f "$f" ] && sh "$f"; done
    sudo -n rm -f "$COV" /usr/share/mip/dmgate-vt-*.dylib; "$DM" light >/dev/null 2>&1
    [ ! -e "$COVDIR/.made-by-corpus" ] || sudo -n rm -rf "$COVDIR"
    T=$(getconf DARWIN_USER_TEMP_DIR)
    rm -f "$T"/dm-coverage-*.log "$T"/*/dm-coverage-*.log
    rm -rf "$T"/dm-widgets "$T"/*/dm-widgets "$G/src" "$G/corpus" "$G/winlist" "$G/aqua" "$G/space" "$G/same" "$G/dmgate-AX.app" "$G/build.log" "$G/build"
}
trap finish EXIT; trap 'exit 1' HUP INT TERM
cd $G/src || exit 1
PATH=/usr/local/mavergreen/bin:$PATH
{ shipyard-cmake --preset x86_64 -B $G/build -DDARKMODE_VERSION=0 && shipyard-cmake --build $G/build --target DarkMode.bundle darkmode_cli; } > $G/build.log 2>&1 || { cat $G/build.log >&2; exit 1; }
PROBE=
if [ -n "$probe" ]; then
    cc -O2 -framework CoreFoundation -o $G/viewtree-post gates/vm/viewtree-post.c || exit 1
    PROBE="sh $G/src/gates/vm/probe.sh"
fi
export PROBE
cc -O2 -framework Foundation -framework ApplicationServices -o $G/winlist gates/vm/winlist.m || exit 1
sudo -n rm -rf /usr/share/mip/Bundles/DarkMode.bundle && sudo -n cp -R $G/build/DarkMode.bundle /usr/share/mip/Bundles/ || exit 1
# the system processes load the payload only at launch: restart them so the run has its system fixes
killall SystemUIServer NotificationCenter Dock 2>/dev/null; sleep 6
if [ ! -d "$COVDIR" ]; then
    { sudo -n mkdir -m 755 "$COVDIR" && sudo -n touch "$COVDIR/.made-by-corpus"; } || { echo "corpus: cannot make $COVDIR for the coverage flag" >&2; exit 1; }
fi
sudo -n touch "$COV" || { echo "corpus: cannot write $COV: the run would have no coverage" >&2; exit 1; }
for f in $fixtures; do sh $G/corpus/fixtures/$f.setup.sh || { echo "corpus: fixture $f: setup failed" >&2; exit 1; }; done
if [ -n "$switching" ]; then
    cc -O2 -fobjc-arc -framework Foundation -o $G/aqua gates/vm/aqua.m || exit 1
    cc -O2 -fobjc-arc -framework Foundation -framework ApplicationServices -o $G/space gates/vm/space.m || exit 1
    cc -O2 -framework Foundation -framework ApplicationServices -o $G/same gates/vm/same.m || exit 1
    sh gates/vm/axapp.sh $G || exit 1
    WINLIST=$G/winlist AQUA=$G/aqua SPACE=$G/space SAME=$G/same AXAPP=$G/dmgate-AX.app sh gates/vm/switching-vm.sh $G/corpus $G/out/switching $apps < /dev/null || exit 1
else
    for a in $apps; do WINLIST=$G/winlist sh gates/vm/run-app.sh $G/corpus/$a.corpus $G/out/$a < /dev/null; done
fi
REMOTE
st=$?
[ $st -eq 0 ] || failed "the VM run failed or was cut off (exit $st); cleaned up what could be reached"
ssh "$VM" 'cd /tmp/dmgate/out && tar cf - .' < /dev/null | (cd "$OUT" && tar xf -) || failed "download failed"
leftovers >/dev/null
echo "corpus: results in $OUT"
if [ -n "$switching" ]; then switching_half "$OUT"; else host_half "$OUT" "$apps"; fi
