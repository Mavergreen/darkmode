#!/bin/sh
# platform: macOS-only -- 10.9 VM
# tests/vm/applescript-test.sh <build-dir> — Dark Mode.app's dictionary: `tell application "Dark
# Mode"` gets and sets `dark mode` (a hand choice: Auto off) and `automatic`, through the one switch.
# The helper is the build's: registered with LaunchServices (lsregister -f), so the name resolves to
# it and its dictionary, not to a stale copy, and launched by path with its test hooks (a fake clock
# at noon, a city at 0 N 0 E, no Core Location: no prompt), then checked to be the only Dark Mode and
# the one at the build's path. Needs darkmode and Dark Mode.app in <build-dir>, in an Aqua session.
# Leaves the user's mode, Auto and the helper's keys as it found them; quits only the helper it began.
B=${1:-.}
DM=$B/darkmode APP=$(cd "$B" && pwd)/"Dark Mode.app"
HELPER="$APP/Contents/MacOS/Dark Mode"
D=dev.mavergreen.darkmode
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
fail=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL - $1${2:+ ($2)}"; fail=1; }
[ -x "$HELPER" ] || { echo "FAIL - no helper at $HELPER"; echo "APPLESCRIPT FAIL"; exit 1; }
# another helper would answer in this one's place, or switch under the test
if other=$(pgrep -x "Dark Mode"); then
    echo "FAIL - another Dark Mode is running (pid $(echo $other)): unload its LaunchAgent or quit it first"
    echo "APPLESCRIPT FAIL"; exit 1
fi
T=$(mktemp -d "${TMPDIR:-/tmp}/applescript-test.XXXXXX") || exit 1
saved_style=$(defaults read -g AppleInterfaceStyle 2>/dev/null)
saved_auto=$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)
saved_place=$(defaults read $D AutoPlace 2>/dev/null)
saved_lat=$(defaults read $D LastLatitude 2>/dev/null)
saved_lon=$(defaults read $D LastLongitude 2>/dev/null)
hp=
# a second helper osascript may launch (a stale LaunchServices entry): any Dark Mode not running
# before the test (none: it refuses above) and not the one it began. Quit too, within 3 s, or killed.
before=$(pgrep -x "Dark Mode" | tr '\n' ' ')
quit_strays() {
    for s in $(pgrep -x "Dark Mode"); do
        [ "$s" != "$hp" ] || continue
        case " $before" in *" $s "*) continue ;; esac
        kill "$s" 2>/dev/null
        n=30; while kill -0 "$s" 2>/dev/null && [ $n -gt 0 ]; do n=$((n-1)); sleep 0.1; done
        kill -9 "$s" 2>/dev/null
    done
}
restore() {   # restore <key> <saved value> [<type flag>]: the helper's keys, as they were
    if [ -n "$2" ]; then defaults write $D "$1" ${3:-} "$2"; else defaults delete $D "$1" 2>/dev/null; fi
}
cleanup() {
    [ -z "$hp" ] || { kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; }
    quit_strays
    "$LSREG" -u "$APP" 2>/dev/null
    if [ -n "$saved_style" ]; then defaults write -g AppleInterfaceStyle "$saved_style"; else defaults delete -g AppleInterfaceStyle 2>/dev/null; fi
    if [ -n "$saved_auto" ]; then defaults write -g AppleInterfaceStyleSwitchesAutomatically -bool "$([ "$saved_auto" = 1 ] && echo true || echo false)"; else defaults delete -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null; fi
    restore AutoPlace "$saved_place"; restore LastLatitude "$saved_lat" -float; restore LastLongitude "$saved_lon" -float
    rm -rf "$T"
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
status_is() { [ "$("$DM" status)" = "$1" ]; }
logged() { grep -q -e "$1" "$T/log"; }
# as <script line>: the line, told to Dark Mode; its result (or error) in $out
as() { out=$(osascript -e "tell application \"Dark Mode\" to $1" 2>&1); }
diag() { echo "osascript '$out'; status '$("$DM" status)'; log: $(tail -2 "$T/log" | tr '\n' ';')"; }

printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict><key>com.apple.preferences.timezone.selected_city</key><dict><key>Name</key><string>Testville</string><key>Latitude</key><string>0</string><key>Longitude</key><string>0</string></dict></dict></plist>\n' > "$T/city.plist"
printf '1774008000\n120\n\n' > "$T/src"   # 2026-03-20 12:00 UTC (noon at 0 N 0 E), the user idle

# Auto off before the helper starts: scripting it must ask nothing
"$DM" light
"$LSREG" -f "$APP"
: > "$T/log"
env DM_HELPER_SOURCES="$T/src" DM_HELPER_NO_LOCATION=1 DM_HELPER_CITY_PLIST="$T/city.plist" "$HELPER" 2>"$T/log" &
hp=$!
within 50 logged 'auto off' || { bad launch "the helper did not finish launching"; echo "APPLESCRIPT FAIL"; exit 1; }

# the helper answering is this build's: the only Dark Mode running (osascript launched no other, so
# its events reached this one), ours, running the build's executable
ours() {
    [ "$(pgrep -x "Dark Mode" | tr '\n' ' ')" = "$hp " ] || return 1
    p=$(ps -p "$hp" -o comm=)
    [ "$p" = "$HELPER" ]
}

# helper_set_get: set dark mode to true switches to dark by hand; get dark mode says true; Cocoa
# read the dictionary without a warning
"$DM" light
if as 'set dark mode to true' && within 30 status_is dark && as 'get dark mode' && [ "$out" = true ] && ours &&
   ! logged 'sdef warning'
then ok helper_set_get
else bad helper_set_get "$(diag); path '$p'"; fi

# helper_not: set dark mode to not dark mode flips it, each way
"$DM" dark
if as 'set dark mode to not dark mode' && within 30 status_is light &&
   as 'set dark mode to not dark mode' && within 30 status_is dark && as 'get dark mode' && [ "$out" = true ] && ours
then ok helper_not
else bad helper_not "$(diag)"; fi

# helper_automatic: set automatic to true turns Auto on (noon: light); get automatic says true;
# then set dark mode, a hand choice, turns it off again
"$DM" dark
if ! as 'set automatic to true' || ! within 30 status_is "light (auto)" || ! as 'get automatic' || [ "$out" != true ]; then
    bad helper_automatic "$(diag)"
elif as 'set dark mode to true' && within 30 status_is dark && as 'get automatic' && [ "$out" = false ] && ours; then
    ok helper_automatic
else bad helper_automatic "after the hand choice: $(diag)"; fi

# helper_bad_value: a dark mode that is not a boolean is the script's error, and the mode (and Auto)
# stay as they were: by hand dark, then Auto on (noon: light)
bad_value_leaves() {   # bad_value_leaves <status>: each bad value fails and leaves <status>
    for v in '"banana"' '{true, false}'; do
        if as "set dark mode to $v"; then echo "set dark mode to $v did not fail ('$out')"; return 1; fi
        case "$out" in *"(-1700)"*|*"(-10006)"*|*"(-1703)"*) ;; *) echo "set dark mode to $v: '$out'"; return 1 ;; esac
        status_is "$1" || { echo "set dark mode to $v left '$("$DM" status)', not '$1'"; return 1; }
    done
}
"$DM" dark
if ! why=$(bad_value_leaves dark); then bad helper_bad_value "$why"
elif ! as 'set automatic to true' || ! within 30 status_is "light (auto)"; then bad helper_bad_value "Auto did not apply light first; $(diag)"
elif ! why=$(bad_value_leaves "light (auto)"); then bad helper_bad_value "with Auto on: $why"
elif ours; then ok helper_bad_value
else bad helper_bad_value "not ours: $(diag)"; fi
"$DM" light

if [ $fail = 0 ]; then echo "APPLESCRIPT OK"; else echo "APPLESCRIPT FAIL"; exit 1; fi
