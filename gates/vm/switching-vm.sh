#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# gates/vm/switching-vm.sh <corpus-dir> <outdir> <app>... — the switching
# run's VM half, run by corpus.sh --switching with the payload installed and
# MIP on (gates/README.md, "The switching run"). Every app is opened at once,
# each in its first corpus state, and:
#   1. the budget: with MIP switched off (no payload), 10.9's own appearance
#      change (Blue to Graphite and back, gates/vm/aqua), three times; every
#      window watched until it settles. budget.txt: "budget <app> <key> <s>",
#      each window's slowest settle plus MARGIN (each window is captured in
#      the same order every time, so its settle counts its turn too, the same
#      in both), and "live <app> <key>" for a window that changed in two
#      rounds after the first or never settled (live content, a blinking
#      insertion point: its settle is not judged, and no watch waits for it).
#   2. the references, MIP on: every window launched light (ref/<app>.<key>.light0.png)
#      and launched dark (ref/<app>.<key>.dark0.png); windows.txt "<app>\t<key>\t<geom>".
#   3. from light, then from dark: SWITCHES switches, alternating; after
#      each, every window watched until it settles, kept as
#      <start>/<n>/<app>.<key>.png, with settle.txt "<start> <n> <app> <key> <s>"
#      (-1: still changing after CAP seconds), and the screen as
#      <start>/<n>/screen.png (the bar and the Dock, for a person reading it).
#   4. the awkward moments (MOMENTS), to dark and to light: the app relaunched
#      in the other mode, something left open, hidden or moved (what is open
#      captured as it opened, moments/<mode>/<name>/was.<key>.png), the switch,
#      then what was open captured (moments/<mode>/<name>/open.<key>.png) and,
#      once dismissed or shown again, the app's windows
#      (moments/<mode>/<name>/<app>.<key>.png); moments.txt
#      "<mode> moment-<name> <app> <key> [kept=<0|1>]" (kept: the text typed
#      across the switch is all there), and noswitch in a moment's dir whose
#      windows are not like launched afterwards (typing changed the document,
#      pressing an event to show its popover selected it).
#   crash.txt: the apps that left a crash report; system.txt: the pids of
#   SystemUIServer, NotificationCenter and Dock before and after.
# Env: WINLIST (default /tmp/dmgate/winlist), AQUA (default /tmp/dmgate/aqua),
# SPACE (default /tmp/dmgate/space), SAME (default /tmp/dmgate/same),
# MOMENTS (default every one; "" none), DM (the darkmode tool, default /tmp/dmgate/build/darkmode,
# the one corpus.sh builds), LAUNCH (s after launch, 4), SWITCHES (12), CAP (s
# to watch a switch, 30), MARGIN (s added to the budget, 1.5), TRIES (3),
# KEEP (1: every round's capture kept as <dir>/rounds/<app>.<key>.<round>.png,
# to see what a late settle changed; 0).
set -u
C=$1 O=$2; shift 2
APPS=$*
HERE=$(cd "$(dirname "$0")" && pwd)
DM=${DM:-/tmp/dmgate/build/darkmode}
[ -x "$DM" ] || { echo "switching-vm: no darkmode at $DM: build it first: sh gates/corpus.sh builds it there (or set DM)" >&2; exit 1; }
SAMEP=${SAME:-/tmp/dmgate/same}
WL=${WINLIST:-/tmp/dmgate/winlist} AQ=${AQUA:-/tmp/dmgate/aqua} SP=${SPACE:-/tmp/dmgate/space} AXA=${AXAPP:-/tmp/dmgate/dmgate-AX.app}
MOMENTS=${MOMENTS-menu sheet dialog popover hidden minimised space full-screen typing}
LAUNCH=${LAUNCH:-4} SWITCHES=${SWITCHES:-12} CAP=${CAP:-30} MARGIN=${MARGIN:-1.5} TRIES=${TRIES:-3}
MIP=/usr/share/mip
TAB=$(printf '\t')
mkdir -p "$O/ref"
now() { perl -MTime::HiRes=time -e 'printf "%.2f\n", time'; }
expand() { case $1 in "~") echo "$HOME" ;; "~/"*) echo "$HOME/${1#\~/}" ;; *) echo "$1" ;; esac; }

# per app: its bundle id, executable and first state's steps
for a in $APPS; do
    plan=$(sh "$HERE/steps.sh" plan "$C/$a.corpus") || exit 1
    bid=$(echo "$plan" | sed -n 's/^APP //p' | head -1)
    path=$(mdfind "kMDItemCFBundleIdentifier == '$bid'" | head -1)
    [ -n "$path" ] || { echo "switching: no app with bundle id $bid" >&2; exit 1; }
    echo "$bid" > "$O/.bid.$a"
    /usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$path/Contents/Info.plist" > "$O/.exe.$a"
    echo "$plan" | awk '/^STATE /{n++; next} /^(APP|FIXTURE) /{next} n==1' > "$O/.steps.$a"
done
bid() { cat "$O/.bid.$1"; }
exe() { cat "$O/.exe.$1"; }

quit_app() {   # app
    b=$(bid "$1") e=$(exe "$1")
    pgrep -x "$e" >/dev/null || return 0   # (a quit sent to an app not running launches it first)
    osascript -e "tell application id \"$b\" to quit" >/dev/null 2>&1
    n=0; while pgrep -x "$e" >/dev/null && [ $n -lt 12 ]; do sleep 0.5; n=$((n+1)); done
    pkill -9 -x "$e" 2>/dev/null
    [ "$b" = com.apple.finder ] && { killall Finder 2>/dev/null; sleep 2; }
    return 0
}
front() {   # bundle id: activate it and wait (up to 10 s) until it is frontmost,
            # so a step's keystrokes reach it and not the app launched before
    osascript -e "tell application id \"$1\" to activate" >/dev/null 2>&1
    n=0
    while [ $n -lt 20 ]; do
        f=$(osascript -e 'tell application "System Events" to get bundle identifier of first application process whose frontmost is true' 2>/dev/null)
        [ "$f" = "$1" ] && return 0
        sleep 0.5; n=$((n + 1))
    done
    echo "switching: $1 never came to the front" >&2
}
launch_app() {   # app: fresh, its first state's steps
    b=$(bid "$1")
    first=$(head -1 "$O/.steps.$1"); rest=$(cat "$O/.steps.$1")
    case $first in
        "OPEN "*) open -b "$b" "$(expand "${first#OPEN }")" --args -ApplePersistenceIgnoreState YES; rest=$(sed 1d "$O/.steps.$1") ;;
        *) open -b "$b" --args -ApplePersistenceIgnoreState YES ;;
    esac
    sleep "$LAUNCH"
    front "$b"
    echo "$rest" | while IFS= read -r line; do
        [ -n "$line" ] || continue
        arg=${line#* }
        case $line in
            "OPEN "*) open -b "$b" "$(expand "$arg")" ;;
            "OSA "*) front "$b"; osascript -e "$arg" >/dev/null || echo "switching: $1: step failed: $line" >&2 ;;
            "SH "*) sh -c "$arg" < /dev/null || echo "switching: $1: step failed: $line" >&2 ;;
            "WAIT "*) sleep "$arg" ;;
        esac
    done
}
launch_all() {   # mode: every app quit, the mode set, every app launched; $O/wins.cur "<app>\t<key>\t<id>\t<geom>"
    for a in $APPS; do quit_app "$a"; done
    "$DM" "$1" >/dev/null
    sleep 1
    for a in $APPS; do launch_app "$a"; done
    # Finder frontmost, so every capture has the same window key whatever
    # app launched last (the moments are captured so too: their app's
    # windows inactive)
    osascript -e 'tell application "Finder" to activate' >/dev/null 2>&1
    sleep 2
    # until no window moves or resizes between two looks a second apart (up
    # to 15 s): Preview finishes fitting its window to the image well after
    # launch, and a reference taken before it is a size no later launch has
    : > "$O/wins.prev"; n=0
    while :; do
        : > "$O/wins.cur"
        for a in $APPS; do
            pid=$(pgrep -x "$(exe "$a")" | head -1)
            [ -n "$pid" ] && "$WL" "$pid" | sed "s/^/$a$TAB/" >> "$O/wins.cur"
        done
        cut -f1,2,4 "$O/wins.cur" | cmp -s - "$O/wins.prev" && break
        n=$((n + 1)); [ $n -ge 15 ] && { echo "switching: windows still moving after 15 s" >&2; break; }
        cut -f1,2,4 "$O/wins.cur" > "$O/wins.prev"; sleep 1
    done
    rm -f "$O/wins.prev"
}
# the run's windows (windows.txt) with this launch's ids: "<app>\t<key>\t<id>"
ids() {
    while IFS="$TAB" read -r a k g; do
        line=$(awk -F "$TAB" -v a="$a" -v k="$k" '$1 == a && $2 == k { print $3; exit }' "$O/wins.cur")
        [ -n "$line" ] && printf '%s\t%s\t%s\n' "$a" "$k" "$line" || echo "switching: $a $k: not found after this launch" >&2
    done < "$O/windows.txt"
}

# mask <app> <key>: same's optional arguments, the window's width in points
# and its live regions for this run (allow.txt's "switching" rows): what
# changes by itself is not the window still settling
mask() {
    [ -f "$C/allow.txt" ] || return 0
    r=$(awk -v a="$1" -v k="$2" '$1 == a && $2 == "switching" && $3 == k { print $4, $5, $6, $7 }' "$C/allow.txt")
    [ -n "$r" ] || return 0
    w=$(awk -F "$TAB" -v a="$1" -v k="$2" '$1 == a && $2 == k { split($3, g, " "); print g[3]; exit }' "$O/windows.txt")
    echo "${w:-0} $r"
}

# watch <dir> <t0>: capture every window again and again until a round
# changes none but the live ones (changed: as gates/analyze --diff scores
# it, by SAME; a redraw a level off, or a few corner pixels late, is not) (or CAP s pass); <dir>/<app>.<key>.png the last capture,
# <dir>/settle.part "<app> <key> <s> <changes>": from t0 to the first
# capture that showed what it settled on (-1: still changing), and how many
# rounds after the first changed it
watch() {
    d=$1 t0=$2; mkdir -p "$d"; : > "$d/settle.part"
    ids > "$d/.ids"
    round=0 stopped=0
    while :; do
        round=$((round+1)); moved=0; : > "$d/.moved"
        while IFS="$TAB" read -r a k id; do
            f="$d/$a.$k.png"
            screencapture -x -o -l"$id" "$d/.next.png" 2>/dev/null || continue
            t=$(now)
            [ "${KEEP:-0}" = 1 ] && { mkdir -p "$d/rounds"; cp "$d/.next.png" "$d/rounds/$a.$k.$round.png"; }
            if [ ! -f "$f" ] || ! "$SAMEP" "$d/.next.png" "$f" $(mask "$a" "$k"); then
                mv "$d/.next.png" "$f"; echo "$t" > "$d/.at.$a.$k"
                if [ $round -gt 1 ]; then
                    echo "$a.$k" >> "$d/.moved"; echo "$a.$k" >> "$d/.changes"
                    grep -qx "live $a $k" "$O/budget.txt" 2>/dev/null || moved=1
                fi
            fi
        done < "$d/.ids"
        [ $round -gt 1 ] && [ $moved -eq 0 ] && break
        if [ "$(echo "$(now) - $t0 > $CAP" | bc)" = 1 ]; then stopped=1; break; fi
    done
    while IFS="$TAB" read -r a k id; do
        if [ $stopped = 1 ] && grep -qxF "$a.$k" "$d/.moved"; then s=-1   # still changing when the watch stopped
        else s=$(echo "$(cat "$d/.at.$a.$k" 2>/dev/null || echo "$t0") - $t0" | bc); fi
        c=$(grep -cxF "$a.$k" "$d/.changes" 2>/dev/null); echo "$a $k $s ${c:-0}" >> "$d/settle.part"
    done < "$d/.ids"
    rm -f "$d"/.at.* "$d/.next.png" "$d/.ids" "$d/.moved" "$d/.changes"
}
sysp() { for p in SystemUIServer NotificationCenter Dock; do printf '%s=%s ' "$p" "$(pgrep -x $p | head -1)"; done; echo; }

# App Nap off for each app, for the run: with every app open at once a
# window can be wholly covered (on a small screen, Contacts' was), and a
# napping app applies a switch only once it is seen again, so its capture
# showed the mode before. What the run judges is the switch, not the nap.
# Each app's own setting is kept in .nap.<app> and put back.
for a in $APPS; do
    v=$(defaults read "$(bid "$a")" NSAppSleepDisabled 2>/dev/null) || v=-
    echo "$v" > "$O/.nap.$a"
    defaults write "$(bid "$a")" NSAppSleepDisabled -bool YES
done
nap_back() {
    for a in $APPS; do
        [ -f "$O/.nap.$a" ] || continue
        v=$(cat "$O/.nap.$a")
        if [ "$v" = - ]; then defaults delete "$(bid "$a")" NSAppSleepDisabled 2>/dev/null
        else defaults write "$(bid "$a")" NSAppSleepDisabled -bool "$v"; fi
        rm -f "$O/.nap.$a"
    done
}

# Scroll bars shown only while scrolling, for the run: left automatic, the
# system turned every app's to legacy scrollers partway through a run (Font
# Book, Mail, Activity Monitor and Dictionary in the same rounds), and a
# capture with scrollers its reference has not is a switch that failed.
# Legacy scrollers' switching is it_switch's.
bars_was=$(defaults read -g AppleShowScrollBars 2>/dev/null)
defaults write -g AppleShowScrollBars WhenScrolling

# restored on every exit: Blue as it was, MIP on (our turn), light, apps quit, App Nap and scroll bars as they were
aqua_was=$(defaults read -g AppleAquaColorVariant 2>/dev/null)
finish() {
    for a in $APPS; do quit_app "$a"; done
    nap_back
    if [ -n "$bars_was" ]; then defaults write -g AppleShowScrollBars "$bars_was"; else defaults delete -g AppleShowScrollBars 2>/dev/null; fi
    "$AQ" "${aqua_was:-1}" 2>/dev/null   # it writes the preference: restored after
    if [ -n "$aqua_was" ]; then defaults write -g AppleAquaColorVariant -int "$aqua_was"; else defaults delete -g AppleAquaColorVariant 2>/dev/null; fi
    sudo -n rm -f "$MIP/disabled"
    "$DM" light >/dev/null 2>&1
    rm -f "$O"/.bid.* "$O"/.exe.* "$O"/.steps.* "$O/wins.cur"
}
trap finish EXIT; trap 'exit 1' HUP INT TERM
start=$(date +%s); touch "$O/.start"

# 1. the budget, no payload
sudo -n touch "$MIP/disabled"
launch_all light
cut -f1,2,4 "$O/wins.cur" > "$O/windows.txt"
: > "$O/budget.part"
for i in $(seq "$TRIES"); do
    for v in 6 1; do
        t0=$(now); "$AQ" $v; watch "$O/budget/$i.$v" "$t0"
        cat "$O/budget/$i.$v/settle.part" >> "$O/budget.part"
    done
done
rm -f "$O/budget.txt"   # (no live windows known while it is measured)
awk -v m="$MARGIN" '{ w = $1 " " $2 } $3 < 0 || $4 >= 2 { live[w] = 1 } $3 > b[w] { b[w] = $3 }
    END { for (w in b) if (!(w in live)) printf "budget %s %.2f\n", w, b[w] + m; for (w in live) print "live " w }' "$O/budget.part" | sort > "$O/budget.tmp"
mv "$O/budget.tmp" "$O/budget.txt"
sudo -n rm -f "$MIP/disabled"

# 2. the references
launch_all light
cut -f1,2,4 "$O/wins.cur" > "$O/windows.txt"
sysp | sed 's/^/before /' > "$O/system.txt"
ids | while IFS="$TAB" read -r a k id; do screencapture -x -o -l"$id" "$O/ref/$a.$k.light0.png"; done
launch_all dark
ids | while IFS="$TAB" read -r a k id; do screencapture -x -o -l"$id" "$O/ref/$a.$k.dark0.png"; done

# 3. the switches, from each start
: > "$O/settle.txt"
for start_mode in light dark; do
    launch_all $start_mode
    m=$start_mode
    for n in $(seq "$SWITCHES"); do
        [ $m = light ] && m=dark || m=light
        t0=$(now); "$DM" $m >/dev/null
        watch "$O/from-$start_mode/$n" "$t0"
        screencapture -x "$O/from-$start_mode/$n/screen.png" 2>/dev/null
        cut -d' ' -f1-3 "$O/from-$start_mode/$n/settle.part" | sed "s/^/from-$start_mode $n /" >> "$O/settle.txt"
        rm -f "$O/from-$start_mode/$n/settle.part"
    done
done
# 4. the awkward moments
relaunch() {   # app mode: the app alone quit and launched again in mode; its windows in wins.cur again
    # (up to 3 tries: a step's keystroke is now and then lost to an app just
    # launched, so TextEdit's second document never opened, and the moment
    # judged one window of two)
    try=0
    while :; do
        try=$((try + 1))
        quit_app "$1"; "$DM" "$2" >/dev/null; sleep 1; launch_app "$1"; sleep 2
        grep -v "^$1$TAB" "$O/wins.cur" > "$O/wins.tmp"
        pid=$(pgrep -x "$(exe "$1")" | head -1)
        [ -n "$pid" ] && "$WL" "$pid" | sed "s/^/$1$TAB/" >> "$O/wins.tmp"
        missing=$(awk -F "$TAB" -v a="$1" 'NR == FNR { if ($1 == a) have[$2] = 1; next } $1 == a && !($2 in have) { n++ } END { print n + 0 }' "$O/wins.tmp" "$O/windows.txt")
        [ "$missing" = 0 ] || [ $try -ge 3 ] && break
        echo "switching: $1: relaunched without $missing window(s); again" >&2
    done
    mv "$O/wins.tmp" "$O/wins.cur"
}
app_ids() { ids | awk -F "$TAB" -v a="$1" '$1 == a'; }   # the run's windows of one app: app, key, id
open_capture() {   # app dir [as]: every window of the app the run does not know (a sheet, a dialog, a popover), as <as>.<key>.png (open); its list in <as>.txt
    pid=$(pgrep -x "$(exe "$1")" | head -1) as=${3:-open}
    [ -n "$pid" ] && "$WL" "$pid" | tee "$2/$as.txt" | while IFS="$TAB" read -r k id g; do
        grep -q "^$1$TAB$k$TAB" "$O/windows.txt" || screencapture -x -o -l"$id" "$2/$as.$k.png" 2>/dev/null
    done
}
ax() {   # command args: dmgate-AX (gates/vm/ax.m) run as its own app; what it printed; its status
    f=$O/.ax.out; rm -f "$f"
    open -g -W -n "$AXA" --args "$f" "$@" 2>/dev/null
    [ -f "$f" ] || return 1
    sed '$d' "$f"; st=$(tail -1 "$f" | sed -n 's/^exit //p'); rm -f "$f"
    return "${st:-1}"
}
se() { osascript -e "tell application \"System Events\" to $1" >/dev/null 2>&1; }
TYPED="the quick brown fox jumps"
# (keystrokes through System Events, everything else through dmgate-AX:
# TextEdit's Save panel service starts with it, takes its creator code, and
# so gets every Apple event sent to TextEdit, by name or by id)
moment() {   # name app target
    name=$1 app=$2 target=$3 p=$(exe "$2")
    apid() { pgrep -x "$p" | head -1; }
    [ $target = dark ] && other=light || other=dark
    d=$O/moments/$target/$name; mkdir -p "$d"
    relaunch "$app" "$other"
    se "set frontmost of process \"$p\" to true"; sleep 1
    bg=
    case $name in
        menu) se "tell process \"$p\" to click menu bar item \"Format\" of menu bar 1" & bg=$!; sleep 2 ;;
        sheet) se 'keystroke "s" using {command down}'; sleep 2 ;;
        dialog) mkdir -p "$O/dmgate-folder"; open -a "$p" "$O/dmgate-folder"; sleep 3 ;;   # "cannot open files in the folder format"
        popover) ax press "$(apid)" "dmgate-" >/dev/null || echo "switching: moment popover: no event pressed" >&2; sleep 2 ;;
        hidden) se "set visible of process \"$p\" to false"; sleep 1 ;;
        minimised) ax minimise "$(apid)" 1 || echo "switching: moment minimised: not minimised" >&2; sleep 2 ;;
        space) here=$("$SP" current); there=$("$SP" new)
               app_ids "$app" | while IFS="$TAB" read -r a k id; do "$SP" move "$id" "$here" "$there"; done; sleep 1 ;;
        full-screen) se 'keystroke "f" using {command down, control down}'; sleep 3 ;;
        typing) osascript -e "tell application \"System Events\" to repeat with c in characters of \"$TYPED\"
                    keystroke c
                    delay 0.1
                end repeat" >/dev/null 2>&1 & bg=$!; sleep 1 ;;
    esac
    screencapture -x "$d/before.png"   # the whole screen, the moment open, before the switch and after
    case $name in sheet|dialog|popover) open_capture "$app" "$d" was ;; esac   # as it opens in the other mode
    "$DM" "$target" >/dev/null; sleep 3
    screencapture -x "$d/screen.png"
    case $name in sheet|dialog|popover) open_capture "$app" "$d" ;;
        full-screen|typing) [ -n "$bg" ] && wait "$bg"; bg=
            app_ids "$app" | while IFS="$TAB" read -r a k id; do screencapture -x -o -l"$id" "$d/open.$k.png"; done ;;
    esac
    case $name in
        menu|sheet|popover) se 'key code 53'; sleep 2 ;;
        dialog) se 'key code 36'; sleep 2; rmdir "$O/dmgate-folder" ;;
        hidden) se "set visible of process \"$p\" to true"; sleep 2 ;;
        minimised) ax minimise "$(apid)" 0 || echo "switching: moment minimised: not shown again" >&2; sleep 2 ;;
        space) "$SP" show "$there" "$here"; sleep 2   # its Space shown, then the windows brought back
               app_ids "$app" | while IFS="$TAB" read -r a k id; do "$SP" move "$id" "$there" "$here"; done
               "$SP" show "$here" "$there"; "$SP" destroy "$there"; sleep 2 ;;
        full-screen) se 'keystroke "f" using {command down, control down}'; sleep 3 ;;
    esac
    [ -n "$bg" ] && { kill "$bg" 2>/dev/null; wait "$bg" 2>/dev/null; }
    kept=
    if [ $name = typing ]; then
        txt=$(ax text "$(apid)")
        printf '%s\n' "$txt" > "$d/typed.txt"
        [ "$txt" = "$TYPED" ] && kept=" kept=1" || kept=" kept=0"
    fi
    # the app's windows inactive, as launch_all leaves them
    se 'set frontmost of process "Finder" to true'; sleep 1
    case $name in
        typing|popover) : > "$d/noswitch" ;;   # the document or the selection changed: not like launched
        *) app_ids "$app" | while IFS="$TAB" read -r a k id; do screencapture -x -o -l"$id" "$d/$a.$k.png"; done ;;
    esac
    app_ids "$app" | while IFS="$TAB" read -r a k id; do echo "$target moment-$name $a $k$kept" >> "$O/moments.txt"; done
    quit_app "$app"
}
: > "$O/moments.txt"
for target in dark light; do
    for name in $MOMENTS; do
        case $name in popover) app=calendar ;; *) app=textedit ;; esac
        case " $APPS " in *" $app "*) moment "$name" "$app" "$target" ;; *) echo "switching: moment $name: $app is not in this run" >&2 ;; esac
    done
done
sysp | sed 's/^/after /' >> "$O/system.txt"
: > "$O/crash.txt"
for a in $APPS; do
    find "$HOME/Library/Logs/DiagnosticReports" -name "$(exe "$a")_*.crash" -newer "$O/.start" 2>/dev/null | grep -q . && echo "$a" >> "$O/crash.txt"
done
rm -f "$O/.start" "$O/budget.part"
echo "switching: $(wc -l < "$O/windows.txt" | tr -d ' ') window(s), $(wc -l < "$O/settle.txt" | tr -d ' ') settles; $(grep -c '^live' "$O/budget.txt") live"
exit 0
