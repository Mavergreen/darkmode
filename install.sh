#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# Installs darkmode as a MIP plugin (https://github.com/Wowfunhappy/MIP), as root:
#   /usr/share/mip/Bundles/DarkMode.bundle   the payload; MIP loads it into the apps targets.conf allows
#   /Library/Application Support/DarkMode/   the `darkmode` switch and its mode file
# MIP must already be installed.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="/Library/Application Support/DarkMode"
MIP=/usr/share/mip
[ -f "$MIP/loader.dylib" ] || { echo "install.sh: MIP is not installed ($MIP/loader.dylib missing); install it first" >&2; exit 1; }
B=${TMPDIR:-/tmp}/darkmode-install
PATH=/usr/local/mavergreen/bin:$PATH
(cd "$DIR" && shipyard-cmake --preset x86_64 -B "$B" -DDARKMODE_VERSION=0 >/dev/null && shipyard-cmake --build "$B" --target DarkMode.bundle darkmode_cli >/dev/null) || exit 1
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
echo "installed. Apps load darkmode when they next launch. Use: darkmode dark | darkmode light"
