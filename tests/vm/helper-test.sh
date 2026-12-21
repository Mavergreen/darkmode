#!/bin/sh
# platform: macOS-only -- 10.9 VM, Aqua session
# tests/vm/helper-test.sh <build-dir> — Dark Mode.app running Auto: it switches at sunset and sunrise
# through the one switch, waits for the user to be idle, notes which place it uses, and leaves the
# mode alone when Auto is off. Runs the helper's executable directly (never its LaunchAgent) with its
# test hooks: DM_HELPER_SOURCES (a file: the fake now, then the idle seconds, a line each),
# DM_HELPER_CITY_PLIST, DM_HELPER_NO_LOCATION=1 (Core Location is never started here, so no
# prompt, nor asked whether it is allowed: the machine's answer does not reach these cases) and DM_HELPER_AUTH=denied (the user's "Don't Allow"). Needs darkmode and Dark Mode.app in <build-dir>. Leaves the user's mode, Auto and the
# helper's keys as it found them. payload_reaches_helper also needs passwordless sudo, MIP installed
# and a built DarkMode.bundle (SKIP without them); it switches MIP on for itself, then back as it was.
B=${1:-.}
DM=$B/darkmode HELPER="$B/Dark Mode.app/Contents/MacOS/Dark Mode"
D=dev.mavergreen.darkmode
fail=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL - $1${2:+ ($2)}"; fail=1; }
[ -x "$HELPER" ] || { echo "FAIL - no helper at $HELPER"; echo "HELPER FAIL"; exit 1; }
# another helper (its LaunchAgent, a stray run) would switch too and fight the fake clock
if other=$(pgrep -x "Dark Mode"); then
    echo "FAIL - another Dark Mode is running (pid $(echo $other)): unload its LaunchAgent or quit it first"
    echo "HELPER FAIL"; exit 1
fi
T=$(mktemp -d "${TMPDIR:-/tmp}/helper-test.XXXXXX") || exit 1
saved_style=$(defaults read -g AppleInterfaceStyle 2>/dev/null)
saved_auto=$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)
saved_place=$(defaults read $D AutoPlace 2>/dev/null)
saved_lat=$(defaults read $D LastLatitude 2>/dev/null)
saved_lon=$(defaults read $D LastLongitude 2>/dev/null)
hp= bp=
MIP=/usr/share/mip; BUNDLE=$MIP/Bundles/DarkMode.bundle
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
mip_touched=0 mip_was_off=1
mip_restore() {   # MIP switched as it was found (off, or on) and the installed bundle put back
    sudo -n touch $MIP/disabled   # off while the bundle is swapped back
    sudo -n rm -rf "$BUNDLE"; [ ! -d "$T/orig.bundle" ] || sudo -n cp -R "$T/orig.bundle" "$BUNDLE"
    [ $mip_was_off = 1 ] || sudo -n rm -f $MIP/disabled
    mip_touched=0
}
stop_helper() { [ -z "$hp" ] || { kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; }; hp=; }
restore() {   # restore <key> <saved value> [<type flag>]: the helper's keys, as they were
    if [ -n "$2" ]; then defaults write $D "$1" ${3:-} "$2"; else defaults delete $D "$1" 2>/dev/null; fi
}
cleanup() {
    stop_helper
    [ -z "$bp" ] || { kill "$bp" 2>/dev/null; wait "$bp" 2>/dev/null; }
    [ $mip_touched = 0 ] || mip_restore
    [ ! -d "$T/Blocked.app" ] || "$LSREG" -u "$T/Blocked.app" 2>/dev/null
    sudo -n rm -rf "$T/orig.bundle" 2>/dev/null
    if [ -n "$saved_style" ]; then defaults write -g AppleInterfaceStyle "$saved_style"; else defaults delete -g AppleInterfaceStyle 2>/dev/null; fi
    if [ -n "$saved_auto" ]; then defaults write -g AppleInterfaceStyleSwitchesAutomatically -bool "$([ "$saved_auto" = 1 ] && echo true || echo false)"; else defaults delete -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null; fi
    restore AutoPlace "$saved_place"; restore LastLatitude "$saved_lat" -float; restore LastLongitude "$saved_lon" -float
    rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# A place with a known sun: 0 N 0 E on the 2026 March equinox, sunrise near 06:00 UTC, sunset near 18:00.
NIGHT=1773972000   # 2026-03-20 02:00 UTC
NOON=1774008000    # 2026-03-20 12:00 UTC
EVENING=1774036800 # 2026-03-20 20:00 UTC
plist() {   # plist <file> <dict body>
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict>%s</dict></plist>\n' "$2" > "$1"
}
plist "$T/city.plist" '<key>com.apple.preferences.timezone.selected_city</key><dict><key>Name</key><string>Testville</string><key>Latitude</key><string>0</string><key>Longitude</key><string>0</string></dict>'
plist "$T/nocity.plist" '<key>AppleLocale</key><string>en_US</string>'
sources() { printf '%s\n%s\n%s\n' "$1" "$2" "${3:-}" > "$T/src.new" && mv "$T/src.new" "$T/src"; }   # sources <now> <idle> [<lat> <lon>]
start_helper() {   # start_helper <city plist> [env assignments...]: logs to $T/log
    city=$1; shift
    : > "$T/log"
    env DM_HELPER_SOURCES="$T/src" DM_HELPER_NO_LOCATION=1 DM_HELPER_CITY_PLIST="$city" "$@" "$HELPER" 2>"$T/log" &
    hp=$!
}
# within <tenths> <command...>: true as soon as the command is, false once the deadline passes
within() {
    n=$1; shift
    while :; do
        "$@" && return 0
        [ "$n" -gt 0 ] || return 1
        n=$((n-1)); sleep 0.1
    done
}
# holds <tenths> <command...>: true if the command stays true the whole time
holds() {
    n=$1; shift
    while [ "$n" -gt 0 ]; do
        "$@" || return 1
        n=$((n-1)); sleep 0.1
    done
    "$@"
}
status_is() { [ "$("$DM" status)" = "$1" ]; }
logged() { grep -q -e "$1" "$T/log"; }
place_is() { [ "$(defaults read $D AutoPlace 2>/dev/null)" = "$1" ]; }
# the latest step's fake now has reached <t>
reached() { awk -v t="$1" '/ step now=/ { sub(/.*step now=/, ""); n = $1 + 0 } END { exit !(n >= t) }' "$T/log"; }
diag() { echo "status '$("$DM" status)'; log: $(tail -3 "$T/log" | tr '\n' ';')"; }

# auto_off_never_switches: Auto off, after sunset, the user long idle: the helper leaves light alone
"$DM" light
sources $EVENING 120
start_helper "$T/city.plist"
if within 50 logged 'auto off' && holds 50 status_is light; then ok auto_off_never_switches
else bad auto_off_never_switches "$(diag)"; fi
stop_helper

# auto_off_asks_nothing: the real location path (no DM_HELPER_NO_LOCATION), Auto off: the helper
# must not start Core Location, so no CoreLocationAgent (the prompt's process) appears in 10 s. If
# one does, it is killed (no button is clicked: a click would record an answer). The helper must
# still be running at the end.
"$DM" light
sources $EVENING 120
: > "$T/log"
cla_before=$(pgrep -x CoreLocationAgent | tr '\n' ' ')
env DM_HELPER_SOURCES="$T/src" DM_HELPER_CITY_PLIST="$T/city.plist" "$HELPER" 2>"$T/log" &
hp=$!
new_cla() {   # a CoreLocationAgent that was not running before
    for p in $(pgrep -x CoreLocationAgent); do case " $cla_before" in *" $p "*) ;; *) echo $p ;; esac; done
}
no_new_cla() { [ -z "$(new_cla)" ]; }
# ...and the helper is still alive at the end: one that crashed after logging cannot pass
if within 50 logged 'auto off' && holds 100 no_new_cla && kill -0 "$hp" 2>/dev/null; then ok auto_off_asks_nothing
else
    c=$(new_cla); [ -z "$c" ] || kill $c 2>/dev/null
    if kill -0 "$hp" 2>/dev/null; then alive=yes; else alive=no; fi
    bad auto_off_asks_nothing "CoreLocationAgent appeared: '${c}'; helper alive: $alive; $(diag)"
fi
stop_helper

# auto_on_applies_at_once: Auto turned on after sunset switches to dark at once, though the user is busy
"$DM" light
sources $EVENING 0
start_helper "$T/city.plist"
within 50 logged 'auto off'
"$DM" auto
if within 30 status_is "dark (auto)"; then ok auto_on_applies_at_once
else bad auto_on_applies_at_once "$(diag)"; fi
stop_helper

# scheduled_switch_waits: sunrise passes while the user is busy (idle 5 s): still dark 3 s after it;
# once the user is idle 120 s, light within 3 s
"$DM" dark; "$DM" auto
sources $NIGHT 5
start_helper "$T/city.plist"
rise=
if within 50 logged 'dark=1 immediate=1 -> WAIT recheck='; then
    rise=$(sed -n 's/.*dark=1 immediate=1 -> WAIT recheck=\([0-9]*\).*/\1/p' "$T/log" | head -1)
fi
if [ -z "$rise" ]; then bad scheduled_switch_waits "no sunrise planned; $(diag)"
else
    sources $((rise - 1)) 5
    if ! within 80 reached $((rise + 3)); then bad scheduled_switch_waits "the fake clock did not pass sunrise + 3 s; $(diag)"
    elif ! status_is "dark (auto)"; then bad scheduled_switch_waits "switched while the user was busy; $(diag)"
    else
        sources $((rise - 1)) 120
        if within 30 status_is "light (auto)"; then ok scheduled_switch_waits
        else bad scheduled_switch_waits "not light once idle; $(diag)"; fi
    fi
fi
stop_helper

# place_note: no fix and no Date & Time city: the time zone's reference city; a zone with no place
# (Etc/UTC): no place, and the mode stays as it was. Both zones are pinned for the helper (TZ, which
# NSTimeZone's system zone honours), never the machine's own: a 10.9 guest in Etc/UTC has no
# reference city. Europe/Paris rather than the VM's America/New_York, so a pass shows the pin is
# what reached zone.tab.
"$DM" dark; "$DM" auto
sources $NOON 120
defaults delete $D AutoPlace 2>/dev/null
start_helper "$T/nocity.plist" TZ=Europe/Paris
if within 50 place_is "Using Europe/Paris's reference city"; then p1=1; else p1=0; d1="$(defaults read $D AutoPlace 2>/dev/null)"; fi
stop_helper
"$DM" dark; "$DM" auto
defaults delete $D AutoPlace 2>/dev/null
start_helper "$T/nocity.plist" TZ=Etc/UTC
if within 50 place_is "No place: Auto keeps the current mode" && within 30 logged '-> WAIT' && holds 20 status_is "dark (auto)"; then p2=1
else p2=0; d2="AutoPlace '$(defaults read $D AutoPlace 2>/dev/null)'; $(diag)"; fi
stop_helper
if [ $p1 = 1 ] && [ $p2 = 1 ]; then ok place_note
else bad place_note "reference city: ${d1:-ok}; Etc/UTC: ${d2:-ok}"; fi

# hand_choice_wins: Auto on, then Light by hand: Auto is off and the helper stops switching
"$DM" light; "$DM" auto
sources $EVENING 120
start_helper "$T/city.plist"
if ! within 30 status_is "dark (auto)"; then bad hand_choice_wins "Auto did not switch to dark first; $(diag)"
else
    "$DM" light
    f=$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)
    if { [ -z "$f" ] || [ "$f" = 0 ]; } && within 30 logged 'auto off' && holds 30 status_is light; then ok hand_choice_wins
    else bad hand_choice_wins "flag '$f'; $(diag)"; fi
fi
stop_helper

# hand_choice_unnotified: Light by hand is written, and the helper's next step runs before the
# notification reaches it (here the notification never comes: `defaults` writes the keys alone). The
# step must see Auto off and leave the hand choice alone, not switch back to the sun's dark.
"$DM" light; "$DM" auto
sources $EVENING 120
start_helper "$T/city.plist"
if ! within 30 status_is "dark (auto)"; then bad hand_choice_unnotified "Auto did not switch to dark first; $(diag)"
else
    defaults delete -g AppleInterfaceStyleSwitchesAutomatically
    defaults delete -g AppleInterfaceStyle
    if within 30 logged 'auto off' && holds 30 status_is light; then ok hand_choice_unnotified
    else bad hand_choice_unnotified "$(diag)"; fi
fi
stop_helper

# auto_again_applies_at_once: the darkmode notification coalesces, so a quick off-then-on reaches the
# helper as one post with Auto on, as it was. Here the same post: Auto on and the helper waiting for
# the user to be idle (light after sunset, idle 5), then `darkmode auto` again. Auto turned on applies
# at once, so it switches to dark within 3 s rather than waiting for 60 s of idleness.
"$DM" light; "$DM" auto
sources $EVENING 5
start_helper "$T/city.plist"
if ! within 30 status_is "dark (auto)"; then bad auto_again_applies_at_once "Auto did not switch to dark first; $(diag)"
else
    defaults delete -g AppleInterfaceStyle   # light, with no post: the helper waits for idleness
    if ! within 30 logged 'dark=0 immediate=0 -> WAIT' || ! status_is "light (auto)"; then
        bad auto_again_applies_at_once "the helper did not wait while the user was busy; $(diag)"
    else
        "$DM" auto
        if within 30 status_is "dark (auto)"; then ok auto_again_applies_at_once
        else bad auto_again_applies_at_once "$(diag)"; fi
    fi
fi
stop_helper

# first_fix_applies_at_once: Auto on with no place at all (no fix, no city, a zone with none), light
# after sunset while the user is busy (idle 5). The first fix is Auto's first real chance to apply,
# so it applies at once, as Auto turned on does: dark within 3 s, using the location.
"$DM" light; "$DM" auto
sources $EVENING 5
defaults delete $D AutoPlace 2>/dev/null
start_helper "$T/nocity.plist" TZ=Etc/UTC
if ! within 50 place_is "No place: Auto keeps the current mode" || ! status_is "light (auto)"; then
    bad first_fix_applies_at_once "no place first, light: AutoPlace '$(defaults read $D AutoPlace 2>/dev/null)'; $(diag)"
else
    sources $EVENING 5 "0 0"
    if within 30 status_is "dark (auto)" && place_is "Using your location"; then ok first_fix_applies_at_once
    else bad first_fix_applies_at_once "AutoPlace '$(defaults read $D AutoPlace 2>/dev/null)'; $(diag)"; fi
fi
stop_helper

# denied_forgets_fix: the user said "Don't Allow" (DM_HELPER_AUTH=denied): a fix kept from before
# and one arriving now are not used, and the kept one goes; Auto runs on the Date & Time city
"$DM" light; "$DM" auto
sources $NOON 120 "0 0"
defaults write $D LastLatitude -float 0; defaults write $D LastLongitude -float 0
defaults delete $D AutoPlace 2>/dev/null
start_helper "$T/city.plist" DM_HELPER_AUTH=denied
lat_gone() { ! defaults read $D LastLatitude >/dev/null 2>&1 && ! defaults read $D LastLongitude >/dev/null 2>&1; }
if within 50 place_is "Using Testville (Date & Time)" && holds 20 place_is "Using Testville (Date & Time)" && lat_gone; then
    ok denied_forgets_fix
else bad denied_forgets_fix "AutoPlace '$(defaults read $D AutoPlace 2>/dev/null)'; LastLatitude '$(defaults read $D LastLatitude 2>&1 | tail -1)'; $(diag)"; fi
stop_helper
"$DM" light

# payload_reaches_helper: with MIP on and our bundle (targets.conf's block list), the payload loads
# into Dark Mode.app (dev.mavergreen.darkmode.helper: kept off the block list as this case's subject;
# theming it gains nothing, it has no windows), and not into
# an app whose bundle id is dev.mavergreen.darkmode, which the block list names: so MIP's exclusion
# matches the id exactly, not as a prefix. The second app is a copy of the helper with that id. Auto
# is off: neither copy locates or switches.
have_sudo() { [ "$(sudo -n id -u 2>/dev/null)" = 0 ]; }
loaded() { lsof -p "$1" 2>/dev/null | grep -qF "$2"; }   # loaded <pid> <path>
payload_reaches_helper() {
    if ! have_sudo || [ ! -f $MIP/loader.dylib ] || [ ! -d "$B/DarkMode.bundle" ] || [ ! -d "$BUNDLE" ]; then
        echo "SKIP - payload_reaches_helper (needs sudo, MIP, a built DarkMode.bundle and an installed one to put back)"; return
    fi
    "$DM" light
    cp -R "$B/Dark Mode.app" "$T/Blocked.app" &&
        /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier dev.mavergreen.darkmode" "$T/Blocked.app/Contents/Info.plist" ||
        { bad payload_reaches_helper "cannot make the blocked copy"; return; }
    sudo -n cp -R "$BUNDLE" "$T/orig.bundle" || { bad payload_reaches_helper "cannot save the installed bundle"; return; }
    if [ -e $MIP/disabled ]; then mip_was_off=1; else mip_was_off=0; fi
    mip_touched=1
    sudo -n touch $MIP/disabled   # off while the bundle is swapped
    sudo -n rm -rf "$BUNDLE"; sudo -n cp -R "$B/DarkMode.bundle" "$BUNDLE"; sudo -n rm -f $MIP/disabled
    sources $NOON 0
    start_helper "$T/city.plist"
    env DM_HELPER_SOURCES="$T/src" DM_HELPER_NO_LOCATION=1 DM_HELPER_CITY_PLIST="$T/city.plist" \
        "$T/Blocked.app/Contents/MacOS/Dark Mode" 2>"$T/blog" &
    bp=$!
    payload=$BUNDLE/Contents/MacOS/darkmode
    # each copy is past MIP's load point once it has finished launching (it logs "auto off")
    within 100 logged 'auto off'; within 100 grep -q 'auto off' "$T/blog"
    if loaded $hp "$payload"; then h=yes; else h=no; fi
    if loaded $bp $MIP/loader.dylib; then lb=yes; else lb=no; fi
    if loaded $bp "$payload"; then pb=yes; else pb=no; fi
    stop_helper; kill "$bp" 2>/dev/null; wait "$bp" 2>/dev/null; bp=
    mip_restore
    if [ $h = yes ] && [ $lb = yes ] && [ $pb = no ]; then ok payload_reaches_helper
    else bad payload_reaches_helper "payload in the helper: $h; in dev.mavergreen.darkmode: MIP's loader $lb, payload $pb"; fi
}
payload_reaches_helper

if [ $fail = 0 ]; then echo "HELPER OK"; else echo "HELPER FAIL"; exit 1; fi
