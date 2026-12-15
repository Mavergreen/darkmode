#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# Installs darkmode as a MIP plugin (https://github.com/Wowfunhappy/MIP), as root:
#   /usr/share/mip/Bundles/DarkMode.bundle   the payload; MIP loads it into the apps targets.conf allows
#   /Library/Application Support/DarkMode/   the `darkmode` switch and its mode file
#   /usr/local/mavergreen/darkmode/libexec/Dark Mode.app and /Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist
#                                            the helper and its agent, where the package puts them, started now
#                                            in the console user's session
# MIP must already be installed.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="/Library/Application Support/DarkMode"
MIP=/usr/share/mip
[ -f "$MIP/loader.dylib" ] || { echo "install.sh: MIP is not installed ($MIP/loader.dylib missing); install it first" >&2; exit 1; }
B=${TMPDIR:-/tmp}/darkmode-install
PATH=/usr/local/mavergreen/bin:$PATH
(cd "$DIR" && shipyard-cmake --preset x86_64 -B "$B" -DDARKMODE_VERSION=0 >/dev/null && shipyard-cmake --build "$B" --target DarkMode.bundle darkmode_cli dark_mode_app >/dev/null) || exit 1
rm -rf "$MIP/Bundles/DarkMode.bundle"
mkdir -p "$MIP/Bundles"
cp -R "$B/DarkMode.bundle" "$MIP/Bundles/"
mkdir -p "$DEST"
cp "$B/darkmode" "$DEST/darkmode"      # the dark|light|toggle|status CLI
[ -f "$DEST/mode" ] || echo light > "$DEST/mode"
# DEV: make the support dir user-writable so `darkmode` (non-root) can write the mode file.
chmod -R a+rwX "$DEST"
# Convenience symlink so `darkmode dark|light` works from any shell on PATH.
mkdir -p /usr/local/bin && ln -sf "$DEST/darkmode" /usr/local/bin/darkmode || true
HELPER="/usr/local/mavergreen/darkmode/libexec/Dark Mode.app"
AGENT=/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist
rm -rf "$HELPER"
mkdir -p "$(dirname "$HELPER")"
cp -R "$B/Dark Mode.app" "$HELPER"
cp "$DIR/packaging/dev.mavergreen.darkmode.helper.plist" "$AGENT"
chmod 644 "$AGENT"
# platform: as the console user, in their session (the package's postinstall does the same for each user):
#   root's own launchctl would load it into root's bootstrap, not the Aqua session
uid=$(stat -f %u /dev/console)
lw=$(ps -axo pid=,uid=,comm= | awk -v u="$uid" '$2 == u && $3 ~ /\/loginwindow$/ { print $1; exit }')
if [ "$uid" != 0 ] && [ -n "$lw" ]; then
    launchctl bsexec "$lw" chroot -u "$uid" -g "$(id -g "$uid")" / launchctl unload -S Aqua "$AGENT" 2>/dev/null || true
    launchctl bsexec "$lw" chroot -u "$uid" -g "$(id -g "$uid")" / launchctl load -S Aqua "$AGENT" ||
        echo "install.sh: Dark Mode.app did not start now; it starts at the next login" >&2
fi
echo "installed. Apps load darkmode when they next launch. Use: darkmode dark | darkmode light"
