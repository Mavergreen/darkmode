#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# usage: vmshot.sh <bundle-id> [path-to-open] [light]
# One look-and-fix step on the 10.9.5 VM ("ssh mavericks"), run from the host:
# build the payload from this tree, refresh the MIP bundle, relaunch the app
# in dark mode (or light, for comparison), and bring back a screenshot.
# Needs MIP installed on the VM and switched on (no /usr/share/mip/disabled):
# that is our turn on the shared VM. It refuses otherwise and changes nothing.
#   sh vmshot.sh com.apple.finder ~
#   sh vmshot.sh com.apple.TextEdit
# Env: VM (ssh host, default mavericks), WAIT (seconds after launch, default 6),
#      OUT (host directory for screenshots, default $TMPDIR/vmshot).
set -eu
BID=${1:?usage: vmshot.sh <bundle-id> [path-to-open] [light]}
OPEN=${2:-}
MODE=dark; [ "${3:-}" = light ] && MODE=light
VM=${VM:-mavericks}
WAIT=${WAIT:-6}
OUT=${OUT:-${TMPDIR:-/tmp}/vmshot}
DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"
SHOT="$OUT/$(date +%Y%m%d-%H%M%S)-$BID-$MODE.png"

# ssh joins arguments into one command line, so an empty one would vanish: send "-".
ssh "$VM" sh -s "$DIR" "$BID" "$MODE" "$WAIT" "${OPEN:--}" <<'REMOTE'
set -eu
SRC=$1 BID=$2 MODE=$3 WAIT=$4 OPEN=$5
[ "$OPEN" = - ] && OPEN=
[ -f /usr/share/mip/loader.dylib ] || { echo "vmshot: MIP is not installed on the VM" >&2; exit 3; }
[ ! -e /usr/share/mip/disabled ] || { echo "vmshot: MIP is switched off (/usr/share/mip/disabled); is it our turn?" >&2; exit 3; }
B=/tmp/dmbuild
mkdir -p $B
rsync -a --delete --exclude '*.o' --exclude '/it_*' --exclude '/sanity_checks' "$SRC/" $B/ 2>/dev/null || { rm -rf $B; cp -R "$SRC" $B; }
cd $B
PATH=/usr/local/mavergreen/bin:$PATH
{ shipyard-cmake --preset x86_64 -B $B-x86_64 -DDARKMODE_VERSION=0 && shipyard-cmake --build $B-x86_64 --target DarkMode.bundle darkmode_cli; } >/tmp/vmshot-build.log 2>&1 || { cat /tmp/vmshot-build.log >&2; exit 1; }
sudo -n rm -rf /usr/share/mip/Bundles/DarkMode.bundle
sudo -n cp -R $B-x86_64/DarkMode.bundle /usr/share/mip/Bundles/
$B-x86_64/darkmode $MODE >/dev/null   # this tree's switch, the one the payload follows
osascript -e "tell application id \"$BID\" to quit" >/dev/null 2>&1 || true
EXE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$(mdfind "kMDItemCFBundleIdentifier == '$BID'" | head -1)/Contents/Info.plist" 2>/dev/null || true)
[ -n "$EXE" ] && { n=0; while pgrep -x "$EXE" >/dev/null && [ $n -lt 12 ]; do sleep 0.5; n=$((n+1)); done; pkill -9 -x "$EXE" 2>/dev/null || true; }
[ "$BID" = com.apple.finder ] && { killall Finder 2>/dev/null || true; sleep 2; }
if [ -n "$OPEN" ]; then open -b "$BID" "$OPEN"; else open -b "$BID"; fi
sleep "$WAIT"
P=$( [ -n "$EXE" ] && pgrep -x "$EXE" | head -1 || true)
if [ -n "$P" ]; then
  vmmap "$P" 2>/dev/null | grep -q DarkMode.bundle && echo "vmshot: payload loaded in $EXE ($P)" || echo "vmshot: WARNING payload NOT loaded in $EXE ($P)" >&2
fi
screencapture -x /tmp/vmshot.png 2>/dev/null
REMOTE
scp -q "$VM:/tmp/vmshot.png" "$SHOT"
echo "$SHOT"
