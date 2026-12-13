#!/bin/sh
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
(cd "$DIR" && shipyard-cmake --preset x86_64 -B "$B" >/dev/null && shipyard-cmake --build "$B" --target DarkMode.bundle darkmode_cli >/dev/null)
rm -rf "$MIP/Bundles/DarkMode.bundle"
mkdir -p "$MIP/Bundles"
cp -R "$B/DarkMode.bundle" "$MIP/Bundles/"
mkdir -p "$DEST"
cp "$B/darkmode" "$DEST/darkmode"      # the dark|light|toggle|status CLI
[ -f "$DEST/mode" ] || echo light > "$DEST/mode"
# DEV: make the support dir user-writable so `darkmode` (non-root) can write the mode file.
chmod -R a+rwX "$DEST"
# ONE-TIME MIGRATION off the injector daemon (retired 2026-11-29, for MIP): left loaded, it keeps
# injecting its own old copy of the payload beside the MIP bundle. Unload each daemon it was ever
# installed as and remove its files; best-effort, never fatal. The mode file is kept.
# DELETABLE once no pre-MIP install survives.
for old in /Library/LaunchDaemons/dev.mavergreen.darkmoded.plist \
           /Library/LaunchDaemons/dev.modernmavericks.darkmoded.plist; do
  [ -f "$old" ] || continue
  launchctl unload -w "$old" 2>/dev/null || true
  rm -f "$old" || echo "install.sh: could not remove $old; the old injector would keep running" >&2
done
rm -f "$DEST/darkmoded" "$DEST/darkmode.dylib" "$DEST/targets.conf" /var/log/darkmoded.log
# Convenience symlink so `darkmode dark|light` works from any shell on PATH.
mkdir -p /usr/local/bin && ln -sf "$DEST/darkmode" /usr/local/bin/darkmode || true
echo "installed. Apps load darkmode when they next launch. Use: darkmode dark | darkmode light"
