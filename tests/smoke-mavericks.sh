#!/bin/sh
# platform: macOS-only -- verifies the installed Mavericks package, with MIP installed and on, in an Aqua session
set -eu
if [ -z "${DARKMODE_EXPECTED_VERSION:-}" ]; then
  echo 'Set DARKMODE_EXPECTED_VERSION to the version installed by this run.' >&2
  exit 77
fi
prefix=/usr/local/mavergreen/darkmode
dm=/usr/local/mavergreen/bin/darkmode
actual="$(/usr/libexec/PlistBuddy -c 'Print :version' "$prefix/mavergreen.plist")"
[ "$actual" = "$DARKMODE_EXPECTED_VERSION" ] || {
  printf 'FAIL: expected package version %s, installed %s\n' "$DARKMODE_EXPECTED_VERSION" "$actual" >&2
  exit 1
}
# The tests' own setup (MIP switched off, the installed helper's agent unloaded so the helper tests
# run their own: release.yml) leaves nothing here to check: skip. CI runs this first, with MIP on and
# the helper running, where a skip fails the step.
[ ! -e /usr/share/mip/disabled ] || { echo 'SKIP: MIP is switched off (/usr/share/mip/disabled), as for the tests: nothing to check' >&2; exit 77; }
# Dark Mode.app runs in this session: the postinstall loaded its agent for every logged-in user. Its
# whole command line is its executable alone, as the hooks' stray-helper match (packaging/sessions.sh)
# expects.
helper='^/usr/local/mavergreen/darkmode/libexec/Dark Mode\.app/Contents/MacOS/Dark Mode$'
waited=0
until pgrep -u "$(id -u)" -f "$helper" > /dev/null; do
  [ "$waited" -lt 10 ] || {
    echo "FAIL: Dark Mode.app is not running for $(id -un) within 10 s (running: $(pgrep -l -u "$(id -u)" -f 'Dark Mode' | tr '\n' ' '))" >&2
    exit 1
  }
  sleep 1
  waited=$((waited + 1))
done
# the switch answers as the user
st="$("$dm" status)" || { echo "FAIL: $dm status failed" >&2; exit 1; }
case "$st" in
  light|dark|'light (auto)'|'dark (auto)') ;;
  *) echo "FAIL: $dm status said '$st'" >&2; exit 1 ;;
esac
[ "$("$dm" status)" = light ] || { echo "FAIL: a fresh install is not light ($dm status: $("$dm" status))" >&2; exit 1; }
trap 'osascript -e "tell application \"TextEdit\" to quit" >/dev/null 2>&1 || true; "$dm" light >/dev/null 2>&1 || true' EXIT
"$dm" dark
[ "$("$dm" status)" = dark ] || { echo "FAIL: darkmode dark did not take ($dm status: $("$dm" status))" >&2; exit 1; }
open -a TextEdit
waited=0
pid=
until [ -n "$pid" ] && lsof -p "$pid" 2>/dev/null | grep -q 'DarkMode.bundle/Contents/MacOS/darkmode'; do
  [ "$waited" -lt 15 ] || { echo "FAIL: TextEdit (pid ${pid:-none}) has not loaded DarkMode.bundle within 15 s" >&2; exit 1; }
  sleep 1
  waited=$((waited + 1))
  pid="$(pgrep -x TextEdit | head -1 || true)"
done
echo "PASS: darkmode $actual loads into TextEdit"
