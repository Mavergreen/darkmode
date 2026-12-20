#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# it_statusitems.sh — on the 10.9 VM, in a built tree: dm.statusitems.v1 in the
# real SystemUIServer and Notification Center, loaded by MIP.
# Takes MIP's turn only if it is free (/usr/share/mip/disabled present), else
# exits 3 untouched. Installs a DarkMode.bundle with SystemUIServer unblocked and
# every system fix on, restarts SystemUIServer, Notification Center and Finder
# (in front, for the dark bar), grabs every status-bar window in dark and in
# light (./it_statusitems --sui), then in dark with dm.menubar.v2 switched off
# (the bar stays light, so must they), and restores everything on every exit path:
# the installed bundle, the switch file, light, the processes restarted.
# Last line: ITSTATUSITEMS-SUI OK / ITSTATUSITEMS-SUI FAIL.
# Diagnostics (env): IT_START=dark restarts the processes in dark; IT_OFF=<fix>
# switches one fix off in the bundle; IT_SAVE_DARK=<dir> saves each window's
# dark grab as <dir>/<window id>.png; IT_SHOT=<file> a full-screen grab in dark.
set -u
cd "$(dirname "$0")/../.."
MIP=/usr/share/mip
SUPPORT="/Library/Application Support/DarkMode"
[ -f "$MIP/disabled" ] || { echo "it_statusitems.sh: MIP is switched on: not our turn"; exit 3; }
for f in darkmode.dylib darkmode it_statusitems mipbundle.sh proof/records; do
    [ -e "$f" ] || { echo "it_statusitems.sh: $f missing: build first (sh tests/vm-check.sh) and run this from the build directory"; echo "ITSTATUSITEMS-SUI FAIL"; exit 1; }
done
T=$(mktemp -d /tmp/it_statusitems.XXXXXX)
fail=0
expect() { if [ "$2" = 1 ]; then printf '%-60s ok\n' "$1"; else printf '%-60s FAIL\n' "$1"; fail=1; fi; }
restart() { killall SystemUIServer NotificationCenter Finder 2>/dev/null; sleep 6; osascript -e 'tell application "Finder" to activate' >/dev/null 2>&1; sleep 2; }
restore() {
    ./darkmode light >/dev/null 2>&1
    sudo -n rm -rf "$MIP/Bundles/DarkMode.bundle"
    [ -d "$T/DarkMode.bundle.orig" ] && sudo -n cp -R "$T/DarkMode.bundle.orig" "$MIP/Bundles/DarkMode.bundle"
    sudo -n touch "$MIP/disabled"
    killall SystemUIServer NotificationCenter Finder 2>/dev/null
    rm -rf "$T"
}
trap restore EXIT
trap 'exit 1' INT TERM HUP

[ -d "$MIP/Bundles/DarkMode.bundle" ] && cp -R "$MIP/Bundles/DarkMode.bundle" "$T/DarkMode.bundle.orig"
grep -v '^block: com.apple.systemuiserver' targets.conf > "$T/targets.conf"
RECORDS=proof/records sh mipbundle.sh darkmode.dylib "$T/targets.conf" "$T/DarkMode.bundle" proof >/dev/null || { echo "ITSTATUSITEMS-SUI FAIL"; exit 1; }
/usr/libexec/PlistBuddy -c 'Delete :off' "$T/DarkMode.bundle/Contents/Resources/fixes.plist" 2>/dev/null
[ -n "${IT_OFF:-}" ] && /usr/libexec/PlistBuddy -c 'Add :off array' -c "Add :off:0 string $IT_OFF" "$T/DarkMode.bundle/Contents/Resources/fixes.plist"
sudo -n rm -rf "$MIP/Bundles/DarkMode.bundle" && sudo -n cp -R "$T/DarkMode.bundle" "$MIP/Bundles/" && sudo -n rm -f "$MIP/disabled" || { echo "ITSTATUSITEMS-SUI FAIL"; exit 1; }
start=$(date +%s)
./darkmode ${IT_START:-light} >/dev/null
restart

./darkmode dark >/dev/null; sleep 3
IT_SAVE=${IT_SAVE_DARK:-} ./it_statusitems --sui > "$T/dark.txt"   # IT_SAVE_DARK=<dir>: each window's grab too
[ -n "${IT_SHOT:-}" ] && screencapture -x "$IT_SHOT"
./darkmode light >/dev/null; sleep 3
./it_statusitems --sui > "$T/light.txt"
sed 's/^/  dark:  /' "$T/dark.txt"; sed 's/^/  light: /' "$T/light.txt"

n=$(grep -c '^window' "$T/dark.txt")
expect "dark: status-bar windows found" "$([ "$n" -ge 2 ] && echo 1 || echo 0)"
bad=$(awk '$5 > 0 || $7 < 0.85' "$T/dark.txt" | wc -l | tr -d ' ')
awk '$5 > 0 || $7 < 0.85 { print "    still dark: " $0 }' "$T/dark.txt"
expect "dark: every system status item is light" "$([ "$n" -ge 2 ] && [ "$bad" = 0 ] && echo 1 || echo 0)"
stock=$(awk '$9 >= 0.3' "$T/light.txt" | wc -l | tr -d ' ')
expect "light: stock (every item has its dark glyph)" "$([ "$stock" = 0 ] && echo 1 || echo 0)"
# the bar switched off: it stays light, so the status items must stay stock too
/usr/libexec/PlistBuddy -c 'Delete :off' "$T/DarkMode.bundle/Contents/Resources/fixes.plist" 2>/dev/null
/usr/libexec/PlistBuddy -c 'Add :off array' -c 'Add :off:0 string dm.menubar.v2' "$T/DarkMode.bundle/Contents/Resources/fixes.plist"
sudo -n rm -rf "$MIP/Bundles/DarkMode.bundle" && sudo -n cp -R "$T/DarkMode.bundle" "$MIP/Bundles/"
restart
./darkmode dark >/dev/null; sleep 3
./it_statusitems --sui > "$T/baroff.txt"
./darkmode light >/dev/null
sed 's/^/  dark, the bar off: /' "$T/baroff.txt"
n=$(grep -c '^window' "$T/baroff.txt")
stock=$(awk '$9 >= 0.3' "$T/baroff.txt" | wc -l | tr -d ' ')
expect "dark with dm.menubar.v2 off: stock (the bar is light)" "$([ "$n" -ge 2 ] && [ "$stock" = 0 ] && echo 1 || echo 0)"
crashed=0
for f in /Library/Logs/DiagnosticReports/SystemUIServer_*.crash /Library/Logs/DiagnosticReports/NotificationCenter_*.crash; do
    [ -f "$f" ] && [ "$(stat -f %m "$f")" -ge "$start" ] && { echo "    $f"; crashed=1; }
done
expect "SystemUIServer and Notification Center did not crash" "$([ $crashed = 0 ] && echo 1 || echo 0)"
[ $fail = 0 ] && echo "ITSTATUSITEMS-SUI OK" || echo "ITSTATUSITEMS-SUI FAIL"
exit $fail
