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
# MIP switched off, as the tests need it, leaves nothing to load: skip. CI runs this first with MIP on,
# where a skip fails the step.
[ ! -e /usr/share/mip/disabled ] || { echo 'SKIP: MIP is switched off (/usr/share/mip/disabled): nothing would load' >&2; exit 77; }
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
