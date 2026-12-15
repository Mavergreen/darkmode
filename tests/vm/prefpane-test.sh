#!/bin/sh
# platform: macOS-only -- 10.9 VM, Aqua session
# tests/vm/prefpane-test.sh <build-dir> — the Dark Mode row in System Preferences ▸ General: the
# payload (MIP on, this build's DarkMode.bundle) adds Light, Dark and Auto radios and the "Show Dark
# Mode in menu bar" checkbox under 10.9's two-item "Appearance:" pop-up. The pane's controls are read
# through the payload's view-tree probe (gates/vm/probe.sh, coverage on); a radio is clicked by a
# synthesized mouse click at its frame, the pop-up's item by synthesized keys (click: only when the
# topmost window there is this System Preferences'). Needs darkmode, click, viewtree-post,
# gates/vm/viewtree.dylib, Dark Mode.app and DarkMode.bundle in <build-dir>; passwordless sudo, MIP
# installed and an installed bundle to put back; and System Preferences not running (one already
# running is the user's, untouched): without them, SKIP (exit 77). It quits only the instance it
# started. Leaves as it found them: the user's mode and Auto (restored through darkmode, so running
# apps hear it), ShowInMenuBar, AutoPlace, AppleAquaColorVariant, System Preferences' saved window
# frame, MIP's state, the installed bundle and the coverage flag.
# KEEP_TREE=<file>: launch 1's view tree is kept there.
# Last line: PREFPANE OK / PREFPANE FAIL / PREFPANE SKIP: <why>.
B=${1:-.}
DM=$B/darkmode
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../.." && pwd)
D=dev.mavergreen.darkmode
SP="System Preferences"
fail=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL - $1${2:+ ($2)}"; fail=1; }
skip_all() { echo "SKIP - prefpane ($1)"; echo "PREFPANE SKIP: $1"; exit 77; }   # CTest: SKIP_RETURN_CODE
have_sudo() { [ "$(sudo -n id -u 2>/dev/null)" = 0 ]; }
MIP=/usr/share/mip BUNDLE=$MIP/Bundles/DarkMode.bundle
COV="/Library/Application Support/DarkMode/coverage"
for f in darkmode click viewtree-post gates/vm/viewtree.dylib "Dark Mode.app/Contents/MacOS/Dark Mode"; do
    [ -e "$B/$f" ] || { echo "FAIL - no $B/$f"; echo "PREFPANE FAIL"; exit 1; }
done
if ! have_sudo || [ ! -f $MIP/loader.dylib ] || [ ! -d "$B/DarkMode.bundle" ] || [ ! -d "$BUNDLE" ]; then
    skip_all "needs sudo, MIP, a built DarkMode.bundle and an installed one to put back"
fi
pgrep -x "$SP" >/dev/null && skip_all "System Preferences is already running: that one is the user's"

T=$(mktemp -d "${TMPDIR:-/tmp}/prefpane-test.XXXXXX") || exit 1
# what this test runs (osascript loads the payload too, coverage on) logs under $T, removed at the end
TMPDIR=$T; export TMPDIR
APPTMP=$(getconf DARWIN_USER_TEMP_DIR)
saved_style=$(defaults read -g AppleInterfaceStyle 2>/dev/null)
saved_auto=$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)
saved_menu=$(defaults read $D ShowInMenuBar 2>/dev/null)
saved_place=$(defaults read $D AutoPlace 2>/dev/null)
saved_variant=$(defaults read -g AppleAquaColorVariant 2>/dev/null)
FRAME="NSWindow Frame Main Window Frame SystemPreferencesApp 8.0"
saved_frame=$(defaults read com.apple.systempreferences "$FRAME" 2>/dev/null)
if [ -e $MIP/disabled ]; then mip_was_off=1; else mip_was_off=0; fi
if [ -e "$COV" ]; then cov_was=1; else cov_was=0; fi
if [ -e "$APPTMP/dm-widgets" ]; then widgets_were=1; else widgets_were=0; fi
mip_touched=0 sp= pids= hp=
HELPER="$B/Dark Mode.app/Contents/MacOS/Dark Mode"
stop_helper() { [ -z "$hp" ] || { kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; }; hp=; }
quit_sp() {   # the System Preferences this test started, by its pid
    [ -n "$sp" ] || return 0
    osascript -e "tell application \"$SP\" to quit" >/dev/null 2>&1
    within 50 gone "$sp" || { kill "$sp" 2>/dev/null; within 30 gone "$sp" || kill -9 "$sp" 2>/dev/null; }
    sp=
}
cleanup() {
    stop_helper
    quit_sp
    rm -f "$APPTMP/viewtree-hooks"
    if [ $mip_touched = 1 ]; then
        sudo -n touch $MIP/disabled
        sudo -n rm -rf "$BUNDLE"; [ ! -d "$T/orig.bundle" ] || sudo -n cp -R "$T/orig.bundle" "$BUNDLE"
        [ $mip_was_off = 1 ] || sudo -n rm -f $MIP/disabled
    fi
    [ $cov_was = 1 ] || sudo -n rm -f "$COV"
    for p in $pids; do rm -f "$APPTMP/dm-coverage-$p.log"; done
    [ $widgets_were = 1 ] || rm -rf "$APPTMP/dm-widgets"
    # System Preferences (quit by now) writes its frame on quit: the one it had
    if [ -n "$saved_frame" ]; then defaults write com.apple.systempreferences "$FRAME" -string "$saved_frame"; else defaults delete com.apple.systempreferences "$FRAME" 2>/dev/null; fi
    if [ -n "$saved_place" ]; then defaults write $D AutoPlace -string "$saved_place"; else defaults delete $D AutoPlace 2>/dev/null; fi
    if [ -n "$saved_menu" ]; then defaults write $D ShowInMenuBar -bool "$([ "$saved_menu" = 1 ] && echo true || echo false)"; else defaults delete $D ShowInMenuBar 2>/dev/null; fi
    if [ -n "$saved_variant" ]; then defaults write -g AppleAquaColorVariant -int "$saved_variant"; else defaults delete -g AppleAquaColorVariant 2>/dev/null; fi
    # the mode and Auto last, through darkmode: it posts, so running apps (and the menu bar's item,
    # for ShowInMenuBar above) follow, rather than staying drawn as the test left them
    if [ "$saved_style" = Dark ]; then "$DM" dark; else "$DM" light; fi
    [ "$saved_auto" != 1 ] || "$DM" auto
    sudo -n rm -rf "$T" 2>/dev/null; rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# within <tenths> <command...>: true as soon as the command is, false once the deadline passes
within() {
    n=$1; shift
    while :; do
        "$@" && return 0
        [ "$n" -gt 0 ] || return 1
        n=$((n-1)); sleep 0.1
    done
}
gone() { ! kill -0 "$1" 2>/dev/null; }
status_is() { [ "$("$DM" status)" = "$1" ]; }
variant_is() { [ "$(defaults read -g AppleAquaColorVariant 2>/dev/null)" = "$1" ]; }
osa() { osascript -e "$1" 2>&1; }
pane_is_general() { pane_is com.apple.preference.general; }
pane_is() { [ "$(osascript -e "tell application \"$SP\" to id of current pane" 2>/dev/null)" = "$1" ]; }

# this build's bundle installed, MIP on, coverage on (the probe answers only then)
sudo -n cp -R "$BUNDLE" "$T/orig.bundle" || { bad setup "cannot save the installed bundle"; echo "PREFPANE FAIL"; exit 1; }
mip_touched=1
sudo -n touch $MIP/disabled   # off while the bundle is swapped
sudo -n rm -rf "$BUNDLE"; sudo -n cp -R "$B/DarkMode.bundle" "$BUNDLE"; sudo -n rm -f $MIP/disabled
sudo -n touch "$COV"

# open_general: System Preferences launched (none ran before: the new one is ours) on General
open_general() {
    open -b com.apple.systempreferences
    within 100 eval 'sp=$(pgrep -x "$SP" | head -1); [ -n "$sp" ]' || return 1
    pids="$pids $sp"
    general() { osa "tell application \"$SP\" to set current pane to pane id \"com.apple.preference.general\"" >/dev/null; pane_is_general; }
    within 100 general
}
# probe <out>: the running instance's view tree
probe() { POST="$B/viewtree-post" DYLIB="$B/gates/vm/viewtree.dylib" sh "$SRC/gates/vm/probe.sh" "$sp" com.apple.systempreferences "$1" 2>"$T/probe.err"; }

# the controls in a tree (views with a cell, and matrices): "<x> <y> <w> <h>|<class>|<title>|<state>",
# one a line, the window's frame first. <title>: a button's or text field's (gates/vm/viewtree.m), a
# matrix's cells ("<title>=<state>,..."); <state>: a button's state, "items=<n>" for a pop-up.
controls() {
    awk '
    function rect(   r) { match($0, /\[[-0-9]+ [-0-9]+ [-0-9]+ [-0-9]+\]/); return substr($0, RSTART + 1, RLENGTH - 2) }
    function quoted(k,   t) { if (!index($0, " " k "=\"")) return ""; t = substr($0, index($0, " " k "=\"") + length(k) + 3)
                              sub(/" [a-z]+=.*$/, "", t); sub(/"$/, "", t); return t }
    /^WINDOW / { w = 1; next }
    w == 1 && /^  [^ ]/ { print rect() "|WINDOW||"; w = 2; next }
    / cell=/ || $1 == "NSMatrix" {
        st = ""
        if (match($0, / (state|items)=[-0-9]+/)) { st = substr($0, RSTART + 1, RLENGTH - 1); sub(/^state=/, "", st) }
        print rect() "|" $1 "|" ($1 == "NSMatrix" ? quoted("cells") : quoted("title")) "|" st
    }' "$1"
}
field() { awk -F'|' -v t="$2" -v f="$3" '$3 == t { print $f; exit }' "$1"; }   # field <controls> <title> <n>
state_of() { field "$1" "$2" 4; }
center_of() { field "$1" "$2" 1 | awk '{ printf "%d %d", $1 + $3 / 2, $2 + $4 / 2 }'; }
# click_on <title>: a synthesized click at that control's centre in launch 1's tree, System
# Preferences brought to the front first (a click on an inactive window only activates it); the
# click tool refuses (and the case fails) when the topmost window there is not this instance's
click_on() {
    xy=$(center_of "$T/c1" "$1")
    [ -n "$xy" ] || { echo "no \"$1\"" > "$T/click.err"; return 1; }
    osa "tell application \"$SP\" to activate" >/dev/null
    "$B/click" "$sp" $xy 2>"$T/click.err"
}
status_auto() { case $("$DM" status) in *" (auto)") return 0 ;; esac; return 1; }
menu_shown() { v=$(defaults read $D ShowInMenuBar 2>/dev/null); [ "${v:-1}" = 1 ] && echo 1 || echo 0; }

# row_present: the row (its label, radios, checkbox and Auto's note) below the two-item pop-up; every
# control of Apple's still there, none under ours, all inside the window. Apple's labels and buttons,
# and a radio of each matrix, as 10.9.5's General pane has them:
APPLE='Appearance:|For Buttons, Menus, and Windows|Highlight color:|Sidebar icon size:|Show scroll bars:|Click in the scroll bar to:|Ask to keep changes when closing documents|Close windows when quitting an application|Recent items:|Use LCD font smoothing when available'
RADIOS='Automatically based on mouse or trackpad|Jump to the next page'
row_check() {   # row_check <controls>: prints what is wrong, nothing if all is well
    awk -F'|' -v apple="$APPLE" -v radios="$RADIOS" '
    function num(s, i,   a) { split(s, a, " "); return a[i] + 0 }
    function overlap(p, q) { return num(p,1) < num(q,1) + num(q,3) && num(q,1) < num(p,1) + num(p,3) &&
                                    num(p,2) < num(q,2) + num(q,4) && num(q,2) < num(p,2) + num(p,4) }
    BEGIN { n = split(apple, A, "|"); for (i = 1; i <= n; i++) want[A[i]] = 1
            n = split(radios, R, "|"); for (i = 1; i <= n; i++) radio[R[i]] = 1
            ours["Dark Mode:"] = ours["Light"] = ours["Dark"] = ours["Auto"] = ours["Show Dark Mode in menu bar"] = 1 }
    $2 == "WINDOW" { win = $1; next }
    $2 == "NSPopUpButton" { pops++; if ($4 == "items=2" && (anchor == "" || num($1,2) < num(anchor,2))) anchor = $1 }
    $2 == "NSMatrix" { for (k in radio) if (index($3, k "=")) seen[k]++ }
    { r[NR] = $1; t[NR] = $3; seen[$3]++
      if (($3 in ours) || index($3, "Switches at sunset and sunrise") == 1) { mine[NR] = 1; if (!($3 in ours)) note++ } }
    END {
        if (win == "") { print "no window"; exit }
        if (anchor == "") print "no two-item pop-up"
        if (pops != 4) print "pop-ups: " pops + 0 " of 4"
        for (k in ours) if (seen[k] != 1) print "\"" k "\" seen " seen[k] + 0 " times"
        if (note != 1) print "Auto'"'"'s note seen " note + 0 " times"
        for (k in want) if (!seen[k]) print "Apple'"'"'s \"" k "\" missing"
        for (k in radio) if (!seen[k]) print "Apple'"'"'s radio \"" k "\" missing"
        for (i in r) {
            if (num(r[i],1) < num(win,1) || num(r[i],2) < num(win,2) || num(r[i],1) + num(r[i],3) > num(win,1) + num(win,3) ||
                num(r[i],2) + num(r[i],4) > num(win,2) + num(win,4)) print "\"" t[i] "\" [" r[i] "] outside the window [" win "]"
            if ((i in mine) && anchor != "" && num(r[i],2) < num(anchor,2) + num(anchor,4)) print "\"" t[i] "\" not below the pop-up"
            if (i in mine) for (j in r) if (!(j in mine) && overlap(r[i], r[j])) print "\"" t[i] "\" overlaps \"" t[j] "\" [" r[j] "]"
        }
    }' "$1"
}

# --- launch 1: light ---
"$DM" light
if ! open_general; then
    bad open_general "System Preferences ${sp:+(pid $sp) }not on General: '$(osascript -e "tell application \"$SP\" to id of current pane" 2>&1)'"
    echo "PREFPANE FAIL"; exit 1
fi
if ! probe "$T/tree1"; then bad row_present "no view tree: $(cat "$T/probe.err")"; echo "PREFPANE FAIL"; exit 1; fi
controls "$T/tree1" > "$T/c1"
[ -z "${KEEP_TREE:-}" ] || cp "$T/tree1" "$KEEP_TREE"
why=$(row_check "$T/c1")
if [ -z "$why" ]; then ok row_present
else bad row_present "$(echo "$why" | tr '\n' ';')"; fi

# opened_light: Light selected, the others not, as `darkmode status` says at open
if [ "$(state_of "$T/c1" Light)/$(state_of "$T/c1" Dark)/$(state_of "$T/c1" Auto)" = 1/0/0 ]; then ok opened_light
else bad opened_light "status '$("$DM" status)'; Light/Dark/Auto states $(state_of "$T/c1" Light)/$(state_of "$T/c1" Dark)/$(state_of "$T/c1" Auto)"; fi

# choice_switches: a click at the Dark radio -> `darkmode status` is dark within 2 s
if ! click_on Dark; then bad choice_switches "$(cat "$T/click.err")"
elif within 20 status_is dark; then ok choice_switches; else bad choice_switches "status '$("$DM" status)'"; fi

# auto_choice: a click at Auto -> Auto on (`darkmode status` ends " (auto)") within 2 s
if ! click_on Auto; then bad auto_choice "$(cat "$T/click.err")"
elif within 20 status_auto; then ok auto_choice; else bad auto_choice "status '$("$DM" status)'"; fi

# hand_choice_ends_auto: with Auto on, a click at Light -> light, Auto off; again from Auto, Dark -> dark
"$DM" auto
if ! click_on Light; then bad hand_choice_ends_auto "$(cat "$T/click.err")"
elif ! within 20 status_is light; then bad hand_choice_ends_auto "Light: status '$("$DM" status)'"
else
    "$DM" auto
    if ! click_on Dark; then bad hand_choice_ends_auto "$(cat "$T/click.err")"
    elif within 20 status_is dark; then ok hand_choice_ends_auto; else bad hand_choice_ends_auto "Dark: status '$("$DM" status)'"; fi
fi

# menu_checkbox: a click at "Show Dark Mode in menu bar" -> ShowInMenuBar flips within 2 s; again -> back
m0=$(menu_shown)
menu_is() { [ "$(menu_shown)" = "$1" ]; }
if ! click_on "Show Dark Mode in menu bar"; then bad menu_checkbox "$(cat "$T/click.err")"
elif ! within 20 menu_is $((1 - m0)); then bad menu_checkbox "still $(menu_shown) after a click"
elif ! click_on "Show Dark Mode in menu bar"; then bad menu_checkbox "$(cat "$T/click.err")"
elif within 20 menu_is "$m0"; then ok menu_checkbox; else bad menu_checkbox "$(menu_shown) after a second click, not $m0"; fi

# reflects_elsewhere: `darkmode light` while the pane is open -> Light selected within 2 s: trees
# taken until one shows it, each stamped with when it was read (no System Events: an ssh session's
# accessibility trust can lapse partway through a suite)
now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time'; }
read_at() { sed -n 's/^TIME //p' "$1"; }
states() { controls "$1" > "$1.c"; echo "$(state_of "$1.c" Light)/$(state_of "$1.c" Dark)/$(state_of "$1.c" Auto)"; }
"$DM" dark
n=0; got=
while [ $n -lt 5 ]; do n=$((n+1)); probe "$T/tree-d" && got=$(states "$T/tree-d") && [ "$got" = 0/1/0 ] && break; done
if [ "$got" != 0/1/0 ]; then bad reflects_elsewhere "Dark not selected after darkmode dark: $got"
else
    # at most 5 trees; one with no TIME line ends the wait (and fails: its time is unknown)
    t0=$(now); "$DM" light; got= took= n=0
    while [ $n -lt 5 ]; do
        n=$((n+1))
        probe "$T/tree-l" || continue
        at=$(read_at "$T/tree-l"); [ -n "$at" ] || { took=; break; }
        took=$(awk -v a="$at" -v b="$t0" 'BEGIN { printf "%.1f", a - b }')
        got=$(states "$T/tree-l")
        [ "$got" = 1/0/0 ] && break
        awk -v t="$took" 'BEGIN { exit !(t > 2) }' && break
    done
    if [ "$got" = 1/0/0 ] && [ -n "$took" ] && awk -v t="$took" 'BEGIN { exit !(t <= 2) }'; then ok reflects_elsewhere
    else bad reflects_elsewhere "Light/Dark/Auto '$got', read ${took:-at an unknown time} s after darkmode light"; fi
fi

# apple_controls_work: Graphite in the Appearance pop-up -> AppleAquaColorVariant 6; Blue -> 1
choose() {   # choose <up|down>: the two-item pop-up opened by a click, the other item by the arrow key
    pxy=$(awk -F'|' '$2 == "NSPopUpButton" && $4 == "items=2" { split($1, a, " "); if (y == "" || a[2] < y) { y = a[2]; c = sprintf("%d %d", a[1] + a[3] / 2, a[2] + a[4] / 2) } } END { print c }' "$T/c1")
    [ -n "$pxy" ] || { echo "no two-item pop-up" > "$T/choose.err"; return 1; }
    osa "tell application \"$SP\" to activate" >/dev/null
    # the keys only once its menu is open there (the click tool waits up to 2 s for it)
    "$B/click" "$sp" $pxy 2>"$T/choose.err" &&
        "$B/click" "$sp" $pxy key "$([ "$1" = down ] && echo 125 || echo 126)" 2>>"$T/choose.err" &&
        "$B/click" "$sp" $pxy key 36 2>>"$T/choose.err"
}
choose down; g=0; within 30 variant_is 6 && g=1
choose up; b=0; within 30 variant_is 1 && b=1
if [ $g = 1 ] && [ $b = 1 ]; then ok apple_controls_work
else bad apple_controls_work "Graphite gave 6: $g; Blue gave 1: $b; $(cat "$T/choose.err" 2>/dev/null)"; fi

# unexpected_layout (Review Focus 5): ds_prefpane_add_row on a bare NSView returns 0 (twice), adds
# nothing, and on a view with a box across the two-item pop-up's row returns 0 and changes nothing;
# one log line in all, and System Preferences keeps running
touch "$APPTMP/viewtree-hooks"
if ! probe "$T/tree2"; then bad unexpected_layout "no view tree: $(cat "$T/probe.err")"
else
    hook=$(grep '^HOOK ds_prefpane_add_row bare' "$T/tree2")
    # and a view across the pop-up's row (a box beside it, down to the bottom): nothing added or moved
    across=$(grep '^HOOK ds_prefpane_add_row across' "$T/tree2")
    logs=$(sudo -n syslog -k PID "$sp" 2>/dev/null | grep -c 'darkmode: General pane')
    if [ "$hook" = "HOOK ds_prefpane_add_row bare 0 0 subviews 0" ] &&
       [ "$across" = "HOOK ds_prefpane_add_row across 0 subviews 2 box {{10, 10}, {120, 280}} frame {{0, 0}, {400, 300}}" ] &&
       [ "$logs" = 1 ] && within 20 kill -0 "$sp" 2>/dev/null; then ok unexpected_layout
    else bad unexpected_layout "hook '$hook'; '$across'; log lines $logs; running: $(kill -0 "$sp" 2>/dev/null && echo yes || echo no)"; fi
fi
rm -f "$APPTMP/viewtree-hooks"

# shown_again: away to the Dock pane and back: the row once (willSelect again adds nothing), as laid out
show() { osa "tell application \"$SP\" to set current pane to pane id \"$1\"" >/dev/null; pane_is "$1"; }
if ! within 100 show com.apple.preference.dock || ! within 100 show com.apple.preference.general; then
    bad shown_again "could not go to the Dock pane and back"
elif ! probe "$T/tree4"; then bad shown_again "no view tree: $(cat "$T/probe.err")"
else
    controls "$T/tree4" > "$T/c4"
    why=$(row_check "$T/c4")
    if [ -z "$why" ]; then ok shown_again; else bad shown_again "$(echo "$why" | tr '\n' ';')"; fi
fi

# place_follows: the helper notes a new place while the pane is open -> Auto's note shows it within
# 2 s (Dark Mode.app run directly with its test hooks: a fake clock, no Core Location, a Date & Time
# city of its own, as tests/vm/helper-test.sh runs it)
place_shown() { controls "$1" > "$1.c"; [ "$(awk -F'|' '$2 == "NSTextField" && $3 ~ /^Using / { print $3; exit }' "$1.c")" = "Using Testville (Date & Time)" ]; }
if pgrep -x "Dark Mode" >/dev/null; then bad place_follows "another Dark Mode is running: its LaunchAgent, or a stray"
else
    defaults delete $D AutoPlace 2>/dev/null
    "$DM" light; "$DM" auto
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>com.apple.preferences.timezone.selected_city</key><dict><key>Name</key><string>Testville</string><key>Latitude</key><string>0</string><key>Longitude</key><string>0</string></dict></dict></plist>\n' > "$T/city.plist"
    printf '1774008000\n0\n\n' > "$T/src"   # 2026-03-20 12:00 UTC: noon at 0 N 0 E, light stays light
    env DM_HELPER_SOURCES="$T/src" DM_HELPER_NO_LOCATION=1 DM_HELPER_CITY_PLIST="$T/city.plist" "$HELPER" 2>"$T/hlog" &
    hp=$!
    if ! within 100 grep -q 'place Using Testville' "$T/hlog"; then bad place_follows "the helper noted no place: $(tail -3 "$T/hlog" | tr '\n' ';')"
    else
        t0=$(now) n=0 shown=0 took=
        while [ $n -lt 5 ]; do
            n=$((n+1))
            probe "$T/tree-p" || continue
            at=$(read_at "$T/tree-p"); [ -n "$at" ] || break
            took=$(awk -v a="$at" -v b="$t0" 'BEGIN { printf "%.1f", a - b }')
            place_shown "$T/tree-p" && { shown=1; break; }
            awk -v t="$took" 'BEGIN { exit !(t > 2) }' && break
        done
        if [ $shown = 1 ] && awk -v t="$took" 'BEGIN { exit !(t <= 2) }'; then ok place_follows
        else bad place_follows "note '$(awk -F'|' '$2 == "NSTextField" && $3 ~ /^Using / { print $3; exit }' "$T/tree-p.c" 2>/dev/null)' read ${took:-?} s after the helper wrote it"; fi
    fi
    stop_helper
    "$DM" light
fi
quit_sp

# --- launch 2: dark ---
"$DM" dark
if ! open_general; then bad opened_dark "System Preferences not on General"
elif ! probe "$T/tree3"; then bad opened_dark "no view tree: $(cat "$T/probe.err")"
else
    controls "$T/tree3" > "$T/c3"
    if [ "$(state_of "$T/c3" Light)/$(state_of "$T/c3" Dark)/$(state_of "$T/c3" Auto)" = 0/1/0 ]; then ok opened_dark
    else bad opened_dark "status '$("$DM" status)'; Light/Dark/Auto states $(state_of "$T/c3" Light)/$(state_of "$T/c3" Dark)/$(state_of "$T/c3" Auto)"; fi
fi
quit_sp

if [ $fail = 0 ]; then echo "PREFPANE OK"; else echo "PREFPANE FAIL"; exit 1; fi
