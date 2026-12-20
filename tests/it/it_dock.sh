#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# it_dock.sh — on the 10.9 VM, in a built tree: dm.dock.v1 in the real Dock,
# loaded by MIP.
# Takes MIP's turn only if it is free (/usr/share/mip/disabled present), else
# exits 3 untouched. Installs a DarkMode.bundle with the Dock unblocked and
# every system fix on, restarts the Dock, measures its shelf (./it_dock) in
# light and dark across switches (the same Dock throughout: it is not
# relaunched), after a restart in dark, at the bottom, left and right (moved
# as System Preferences moves it), and with Launchpad open; restores
# everything on every exit path: the installed bundle, the switch file,
# light, the Dock at the bottom, the Dock restarted.
# Last line: ITDOCK OK / ITDOCK FAIL.
# Diagnostics (env): IT_SHOT=<file> a full-screen grab in dark; IT_DIAG=1
# only restarts the Dock in dark and says whether the payload is loaded.
set -u
cd "$(dirname "$0")/../.."
MIP=/usr/share/mip
[ -f "$MIP/disabled" ] || { echo "it_dock.sh: MIP is switched on: not our turn"; exit 3; }
for f in darkmode.dylib darkmode it_dock mipbundle.sh proof/records; do
    [ -e "$f" ] || { echo "it_dock.sh: $f missing: build first (sh tests/vm-check.sh) and run this from the build directory"; echo "ITDOCK FAIL"; exit 1; }
done
T=$(mktemp -d /tmp/it_dock.XXXXXX)
fail=0
expect() { if [ "$2" = 1 ]; then printf '%-60s ok\n' "$1"; else printf '%-60s FAIL\n' "$1"; fail=1; fi; }
# field <name> from a "mirror ..." line
field() { awk -v k="$1" '{ for (i = 1; i < NF; i++) if ($i == k) print $(i + 1) }'; }
lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a != "" && a + 0 < b + 0) }' && echo 1 || echo 0; }
restart_dock() { killall Dock 2>/dev/null; sleep 6; }
mirror() { sleep "${1:-3}"; ./it_dock --mirror; }
launchpad() {   # the screen's mean with Launchpad open
    open -a Launchpad; sleep 3
    ./it_dock --screen | field mean
    osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1; sleep 2
}
orient() { ./it_dock --orient "$1"; sleep 3; }
restore() {
    ./darkmode light >/dev/null 2>&1
    ./it_dock --orient bottom 2>/dev/null
    defaults delete com.apple.dock orientation 2>/dev/null
    sudo -n rm -rf "$MIP/Bundles/DarkMode.bundle"
    [ -d "$T/DarkMode.bundle.orig" ] && sudo -n cp -R "$T/DarkMode.bundle.orig" "$MIP/Bundles/DarkMode.bundle"
    sudo -n touch "$MIP/disabled"
    killall Dock 2>/dev/null
    rm -rf "$T"
}
trap restore EXIT
trap 'exit 1' INT TERM HUP

[ -d "$MIP/Bundles/DarkMode.bundle" ] && cp -R "$MIP/Bundles/DarkMode.bundle" "$T/DarkMode.bundle.orig"
grep -v '^block: com.apple.dock' targets.conf > "$T/targets.conf"
RECORDS=proof/records sh mipbundle.sh darkmode.dylib "$T/targets.conf" "$T/DarkMode.bundle" proof >/dev/null || { echo "ITDOCK FAIL"; exit 1; }
/usr/libexec/PlistBuddy -c 'Delete :off' "$T/DarkMode.bundle/Contents/Resources/fixes.plist" 2>/dev/null
sudo -n rm -rf "$MIP/Bundles/DarkMode.bundle" && sudo -n cp -R "$T/DarkMode.bundle" "$MIP/Bundles/" && sudo -n rm -f "$MIP/disabled" || { echo "ITDOCK FAIL"; exit 1; }
start=$(date +%s)
./it_dock --orient bottom
defaults delete com.apple.dock orientation 2>/dev/null
./darkmode light >/dev/null
restart_dock

[ -n "${IT_DIAG:-}" ] && { ./darkmode dark >/dev/null; restart_dock; vmmap "$(pgrep -x Dock)" 2>/dev/null | grep -c "DarkMode.bundle/Contents/MacOS" | sed 's/^/  payload images in the Dock: /'; ./it_dock --mirror; [ -n "${IT_SHOT:-}" ] && screencapture -x "$IT_SHOT"; exit 0; }
same() { [ "$(echo "$1" | field pid)" = "$pid" ]; }
l=$(mirror); echo "  light:             $l"
lp_light=$(launchpad)
pid=$(echo "$l" | field pid)
expect "light: the shelf is stock" "$(lt 0.7 "$(echo "$l" | field mean)")"
./darkmode dark >/dev/null
d=$(mirror); echo "  switched to dark:  $d"
[ -n "${IT_SHOT:-}" ] && screencapture -x "$IT_SHOT"
expect "switch to dark: the same Dock, the shelf dark" "$(same "$d" && lt "$(echo "$d" | field mean)" 0.6)"
expect "the running lights show on the dark shelf" "$(lt 0.7 "$(echo "$d" | field lights)")"
lp_dark=$(launchpad)
echo "  Launchpad: light mean $lp_light, dark mean $lp_dark"
expect "Launchpad is its own in dark" "$(awk -v a="$lp_light" -v b="$lp_dark" 'BEGIN { d = a - b; print (a != "" && b != "" && d < 0.05 && d > -0.05) ? 1 : 0 }')"
./darkmode light >/dev/null
l2=$(mirror); echo "  switched to light: $l2"
expect "switch to light: the same Dock, the shelf stock" "$(same "$l2" && lt 0.7 "$(echo "$l2" | field mean)")"
./darkmode dark >/dev/null
restart_dock
r1=$(mirror); pid=$(echo "$r1" | field pid)
r2=$(mirror 10); echo "  restarted in dark: $r1"; echo "  10 s later:        $r2"
expect "restarted in dark: the shelf dark, the Dock stays up" \
    "$(same "$r2" && [ "$(lt "$(echo "$r1" | field mean)" 0.6)$(lt "$(echo "$r2" | field mean)" 0.6)" = 11 ] && echo 1)"
orient left
s1=$(mirror 1); echo "  dark, on the left: $s1"
expect "moved left in dark: the same Dock, the side shelf dark" "$(same "$s1" && lt "$(echo "$s1" | field mean)" 0.45)"
./darkmode light >/dev/null
s2=$(mirror); echo "  light, on the left: $s2"
expect "switch to light on the left: the side shelf stock" "$(same "$s2" && lt 0.6 "$(echo "$s2" | field mean)")"
./darkmode dark >/dev/null
s3=$(mirror); echo "  dark, on the left: $s3"
expect "switch to dark on the left: the side shelf dark" "$(same "$s3" && lt "$(echo "$s3" | field mean)" 0.45)"
orient right
s4=$(mirror 1); echo "  dark, on the right: $s4"
expect "moved right in dark: the side shelf dark" "$(same "$s4" && lt "$(echo "$s4" | field mean)" 0.45)"
orient bottom
b=$(mirror 1); echo "  dark, back at the bottom: $b"
expect "back at the bottom in dark: the shelf dark" "$(same "$b" && lt "$(echo "$b" | field mean)" 0.6)"
./darkmode light >/dev/null
crashed=0
for f in /Library/Logs/DiagnosticReports/Dock_*.crash; do
    [ -f "$f" ] && [ "$(stat -f %m "$f")" -ge "$start" ] && { echo "    $f"; crashed=1; }
done
expect "the Dock did not crash" "$([ $crashed = 0 ] && echo 1 || echo 0)"
[ $fail = 0 ] && echo "ITDOCK OK" || echo "ITDOCK FAIL"
exit $fail
