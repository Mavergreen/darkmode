#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# gates/vm/native-dm.sh light|dark — the system's own Dark Mode (10.14+), set
# through System Events: run-app.sh's DM for a native run (gates/native.sh),
# where there is no payload and no darkmode tool. Prints the mode it set.
set -u
case ${1:-} in
    light) v=false ;;
    dark) v=true ;;
    *) echo "usage: $0 light|dark" >&2; exit 2 ;;
esac
osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $v" >/dev/null || exit 1
now=$(osascript -e 'tell application "System Events" to tell appearance preferences to get dark mode') || exit 1
[ "$now" = "$v" ] || { echo "native-dm: asked for $1, the system says dark mode is $now" >&2; exit 1; }
echo "$1"
