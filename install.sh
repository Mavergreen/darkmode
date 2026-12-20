#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# Installs darkmode as a MIP plugin (https://github.com/Wowfunhappy/MIP), as root:
#   /usr/share/mip/Bundles/DarkMode.bundle   the payload; MIP loads it into the apps targets.conf allows
#   /Library/Application Support/DarkMode/   the `darkmode` switch (each user's mode is their own setting),
#                                            linked from /usr/local/bin; the package leaves both alone
#   /usr/local/mavergreen/darkmode/libexec/Dark Mode.app and /Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist
#                                            the helper and its agent, where the package puts them, started now
#                                            in every logged-in user's session, as the package's postinstall does
# MIP must already be installed.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="/Library/Application Support/DarkMode"
MIP=/usr/share/mip
[ -f "$MIP/loader.dylib" ] || { echo "install.sh: MIP is not installed ($MIP/loader.dylib missing); install it first" >&2; exit 1; }
# a fresh directory of root's own: a predictable path could be made beforehand by anyone, with
# what root then copies into place
B=$(mktemp -d "${TMPDIR:-/tmp}/darkmode-install.XXXXXX") || exit 1
trap 'rm -rf "$B"' EXIT
PATH=/usr/local/mavergreen/bin:$PATH
(cd "$DIR" && shipyard-cmake --preset x86_64 -B "$B" -DDARKMODE_VERSION=0 >/dev/null && shipyard-cmake --build "$B" --target DarkMode.bundle darkmode_cli dark_mode_app >/dev/null) || exit 1
rm -rf "$MIP/Bundles/DarkMode.bundle"
mkdir -p "$MIP/Bundles"
cp -R "$B/DarkMode.bundle" "$MIP/Bundles/"
mkdir -p "$DEST"
rm -f "$DEST/darkmode"                 # a new file, not one an earlier install.sh left 0777
cp "$B/darkmode" "$DEST/darkmode"      # the dark|light|auto|toggle|status|unproven CLI
chmod 755 "$DEST" "$DEST/darkmode"     # an earlier install.sh left them world-writable
# Convenience symlink so `darkmode dark|light` works from any shell on PATH.
mkdir -p /usr/local/bin && ln -sf "$DEST/darkmode" /usr/local/bin/darkmode || true
HELPER="/usr/local/mavergreen/darkmode/libexec/Dark Mode.app"
AGENT=/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist
rm -rf "$HELPER"
mkdir -p "$(dirname "$HELPER")"
cp -R "$B/Dark Mode.app" "$HELPER"
cp "$DIR/packaging/dev.mavergreen.darkmode.helper.plist" "$AGENT"
chmod 644 "$AGENT"
. "$DIR/packaging/sessions.sh"
_dm_sessions | while read -r lw uid; do
    _dm_stop_helper "$lw" "$uid" "$AGENT"
    _dm_as "$lw" "$uid" launchctl load -S Aqua "$AGENT" ||
        echo "install.sh: Dark Mode.app did not start for user $uid now; it starts at the next login" >&2
done
echo "installed. Apps load darkmode when they next launch. Use: darkmode dark | darkmode light"
