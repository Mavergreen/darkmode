#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# gates/vm/run-app.sh <corpus-file> <outdir> — on the VM, run by corpus.sh
# with the payload installed, MIP on and the coverage flag set. For each
# state: light, the app launched fresh, the state's steps, then every window
# of the app captured light (light0), dark, and light again (light1); then
# the app quit, launched fresh in dark, the steps again, and the same windows
# (by key) captured dark (dark0), light (light2) and dark again (dark2):
#   <outdir>/<state>/windows.txt      <key>\t<x> <y> <w> <h>
#   <outdir>/<state>/<key>.{light0,dark,light1,dark0,light2,dark2}.png
#   <outdir>/<state>/pass2.txt        the state had its launched-dark pass
#   <outdir>/<state>/menubar.<capture>.png   the menu bar's strip, for a
#                                     person reading the run (not in windows.txt: not scored)
#   <outdir>/<state>/crash.txt        the app's crash reports since the state began
#   <outdir>/<state>/viewtree.txt     with PROBE: the app's view tree while dark
# and the app's recorded widget artwork in <outdir>/widgets/.
# Env: WINLIST (default /tmp/dmgate/winlist), SETTLE (seconds after a mode
# switch, default 2), STEADY (most extra seconds to wait for windows to stop
# changing after it, default 10), LAUNCH (seconds after launch, default 4); for tests,
# DM (the darkmode tool, default the one corpus.sh builds: /tmp/dmgate/build/darkmode) and ART_TMPDIR (where apps record widget artwork).
# PROBE: a command run as PROBE <pid> <bundle-id> <file> once the dark capture
# has settled (gates/vm/probe.sh); unset, no view tree is taken.
set -u
C=$1 O=$2
HERE=$(cd "$(dirname "$0")" && pwd)
DM=${DM:-/tmp/dmgate/build/darkmode}
[ -x "$DM" ] || { echo "run-app: no darkmode at $DM: build it first: sh gates/corpus.sh builds it there (or set DM)" >&2; exit 1; }
WL=${WINLIST:-/tmp/dmgate/winlist}
SETTLE=${SETTLE:-2} LAUNCH=${LAUNCH:-4} STEADY=${STEADY:-10}
mkdir -p "$O"   # first: an app that cannot run still shows up (its windows MISSING)
plan=$(sh "$HERE/steps.sh" plan "$C") || exit 1
BID=$(echo "$plan" | sed -n 's/^APP //p' | head -1)
APPPATH=$(mdfind "kMDItemCFBundleIdentifier == '$BID'" | head -1)
[ -n "$APPPATH" ] || { echo "run-app: no app with bundle id $BID" >&2; exit 1; }
# Never open a camera app: the VM has a real camera, and every capture of
# its window is a picture of the room it is in.
case $BID in com.apple.PhotoBooth|com.apple.FaceTime)
    echo "run-app: $BID shows the camera; not capturing it" >&2; exit 2 ;;
esac
EXE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APPPATH/Contents/Info.plist")
# Never quit the app a claude session runs in (Terminal, on the VM): quitting
# it ends the session driving this run, and the run with it.
hosts_claude() {
    ps -axo pid=,ppid=,comm= | awk -v exe="$EXE" '
        { par[$1] = $2; full[$1] = $3; n = $3; sub(/.*\//, "", n); name[$1] = n }
        END { for (p in name) if (name[p] == "claude" || full[p] ~ /\/claude\/versions\//) {
                  q = par[p]; while (q > 1) { if (name[q] == exe) { print p; exit } q = par[q] } } }'
}
if [ -n "$(hosts_claude)" ]; then
    echo "run-app: $BID hosts a claude session; not quitting it" >&2; exit 2
fi
TMPD=${ART_TMPDIR:-$(getconf DARWIN_USER_TEMP_DIR)}
art_dirs() { for d in "$TMPD/dm-widgets" "$TMPD/$BID/dm-widgets"; do [ -d "$d" ] && echo "$d"; done; }
mkdir -p "$O/widgets"
for d in $(art_dirs); do rm -rf "$d"; done

expand() { case $1 in "~") echo "$HOME" ;; "~/"*) echo "$HOME/${1#\~/}" ;; *) echo "$1" ;; esac; }
quit_app() {
    osascript -e "tell application id \"$BID\" to quit" >/dev/null 2>&1
    n=0; while pgrep -x "$EXE" >/dev/null && [ $n -lt 12 ]; do sleep 0.5; n=$((n+1)); done
    pkill -9 -x "$EXE" 2>/dev/null
    [ "$BID" = com.apple.finder ] && { killall Finder 2>/dev/null; sleep 2; }
    return 0
}
capture() {   # which
    while IFS="$(printf '\t')" read -r key id geom; do
        screencapture -x -o -l"$id" "$D/$key.$1.png" 2>/dev/null || echo "run-app: $key: no $1 capture" >&2
    done < "$D/winlist.txt"
}
steady() {   # which: capture after a switch, again each second (up to STEADY
    # times) until no window changed: apps redraw at their own pace (Mail
    # takes more than SETTLE to come back light)
    capture "$1"; n=0
    while [ $n -lt "$STEADY" ]; do
        sleep 1; n=$((n+1)); moved=0
        while IFS="$(printf '\t')" read -r key id geom; do
            screencapture -x -o -l"$id" "$D/$key.next.png" 2>/dev/null || continue
            cmp -s "$D/$key.next.png" "$D/$key.$1.png" || moved=1
            mv "$D/$key.next.png" "$D/$key.$1.png"
        done < "$D/winlist.txt"
        [ $moved -eq 0 ] && return 0
    done
    echo "run-app: $st: still redrawing $STEADY s after the switch to $1" >&2
}
# the main screen's width in points (Finder's desktop bounds), for the bar's strip
BARW=$(osascript -e 'tell application "Finder" to get bounds of window of desktop' 2>/dev/null | awk -F', *' '{ print $3 }')
bar() {   # which
    [ -n "$BARW" ] && screencapture -x -R"0,0,$BARW,22" "$D/menubar.$1.png" 2>/dev/null || echo "run-app: no $1 menu bar capture" >&2
}
own_size() {   # drop windows whose capture is not their own size at a whole scale:
    # screencapture -l of a sheet grabs its parent, scored already as itself
    : > "$D/winlist.own"
    while IFS="$(printf '\t')" read -r key id geom; do
        set -- $geom; w=${3:-0} h=${4:-0}
        f="$D/$key.light0.png"
        pw=$(sips -g pixelWidth "$f" 2>/dev/null | awk '/pixelWidth/ {print $2}')
        ph=$(sips -g pixelHeight "$f" 2>/dev/null | awk '/pixelHeight/ {print $2}')
        if [ -n "$pw" ] && [ -n "$ph" ] && [ "$w" -gt 0 ] && [ "$h" -gt 0 ]; then
            s=$(( (pw + w / 2) / w )); [ $s -ge 1 ] || s=1
            dw=$(( pw - s * w )); dh=$(( ph - s * h ))
            if [ ${dw#-} -gt $s ] || [ ${dh#-} -gt $s ]; then
                echo "run-app: $key: captured as ${pw}x${ph}, not its own ${w}x${h} (a sheet); scored with its parent" >&2
                rm -f "$D/$key".*.png; continue
            fi
        fi
        printf '%s\t%s\t%s\n' "$key" "$id" "$geom" >> "$D/winlist.own"
    done < "$D/winlist.txt"
    mv "$D/winlist.own" "$D/winlist.txt"
}

launch_state() {   # mode: the app quit, the mode set, launched fresh, the state's steps; sets pid
    "$DM" "$1" >/dev/null
    quit_app
    sleep 1
    first=$(echo "$steps" | head -1); rest=$steps
    # fresh: no windows restored from an earlier state or run
    case $first in
        "OPEN "*) open -b "$BID" "$(expand "${first#OPEN }")" --args -ApplePersistenceIgnoreState YES; rest=$(echo "$steps" | sed 1d) ;;
        *) open -b "$BID" --args -ApplePersistenceIgnoreState YES ;;
    esac
    sleep "$LAUNCH"
    osascript -e "tell application id \"$BID\" to activate" >/dev/null 2>&1
    echo "$rest" | while IFS= read -r line; do
        [ -n "$line" ] || continue
        arg=${line#* }
        case $line in
            "OPEN "*) open -b "$BID" "$(expand "$arg")" ;;
            "OSA "*) osascript -e "$arg" >/dev/null || echo "run-app: $st: step failed: $line" >&2 ;;
            "SH "*) sh -c "$arg" < /dev/null || echo "run-app: $st: step failed: $line" >&2 ;;
            "WAIT "*) sleep "$arg" ;;
        esac
    done
    sleep 1
    pid=$(pgrep -x "$EXE" | head -1)
}

for st in $(echo "$plan" | sed -n 's/^STATE //p'); do
    D="$O/$st"; mkdir -p "$D"
    steps=$(echo "$plan" | awk -v s="$st" '/^STATE /{on=($2==s);next} /^(APP|FIXTURE) /{next} on')
    touch "$D/.start"
    launch_state light
    : > "$D/winlist.txt"
    [ -n "$pid" ] && "$WL" "$pid" > "$D/winlist.txt"
    capture light0; own_size; bar light0
    "$DM" dark >/dev/null; sleep "$SETTLE"; steady dark; bar dark
    if [ -n "${PROBE:-}" ] && [ -n "$pid" ]; then
        $PROBE "$pid" "$BID" "$D/viewtree.txt" || { rm -f "$D/viewtree.txt"; echo "run-app: $st: no view tree" >&2; }
    fi
    "$DM" light >/dev/null; sleep "$SETTLE"; steady light1; bar light1
    cut -f1,3 "$D/winlist.txt" > "$D/windows.txt"
    # launched dark: the first pass's windows, found again by key (new ids)
    launch_state dark
    : > "$D/winlist2.txt"
    [ -n "$pid" ] && "$WL" "$pid" > "$D/winlist2.txt"
    first_list=$D/winlist.txt
    : > "$D/winlist.dark"
    while IFS="$(printf '\t')" read -r key id geom; do
        line=$(awk -F '\t' -v k="$key" '$1 == k' "$D/winlist2.txt" | head -1)
        if [ -n "$line" ]; then echo "$line" >> "$D/winlist.dark"; else echo "run-app: $st: $key: not found launched dark" >&2; fi
    done < "$first_list"
    mv "$D/winlist.dark" "$D/winlist.txt"
    capture dark0; bar dark0
    "$DM" light >/dev/null; sleep "$SETTLE"; steady light2; bar light2
    "$DM" dark >/dev/null; sleep "$SETTLE"; steady dark2; bar dark2
    : > "$D/pass2.txt"
    "$DM" light >/dev/null
    rm -f "$D/winlist2.txt"
    quit_app
    find "$HOME/Library/Logs/DiagnosticReports" -name "${EXE}_*.crash" -newer "$D/.start" 2>/dev/null |
        sed 's#.*/##' > "$D/crash.txt"
    rm -f "$D/.start"
    echo "run-app: $(basename "$O") $st: $(wc -l < "$D/windows.txt" | tr -d ' ') window(s)"
done
for d in $(art_dirs); do cp "$d"/*.png "$O/widgets/" 2>/dev/null; done
exit 0
