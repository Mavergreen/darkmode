#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# gates/vm/axapp.sh <dir> — build <dir>/dmgate-AX.app from gates/vm/ax.m,
# ad-hoc signed as dev.mavergreen.dmgate-AX, and give that identifier its
# standing Accessibility grant in the system TCC database (approved by the
# maintainer, 2026-11-29; matched to the identifier, so any build satisfies
# it, and refreshed each time). Why an app: gates/vm/ax.m.
set -u
D=$1 A=$1/dmgate-AX.app
HERE=$(cd "$(dirname "$0")" && pwd)
rm -rf "$A"; mkdir -p "$A/Contents/MacOS" || exit 1
cc -O2 -fobjc-arc -framework Foundation -framework ApplicationServices -o "$A/Contents/MacOS/dmgate-AX" "$HERE/ax.m" || exit 1
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>dmgate-AX</string>
<key>CFBundleIdentifier</key><string>dev.mavergreen.dmgate-AX</string>
<key>CFBundleName</key><string>dmgate-AX</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign -f -s - -i dev.mavergreen.dmgate-AX "$A" 2>/dev/null || { echo "axapp: signing failed" >&2; exit 1; }
echo 'identifier "dev.mavergreen.dmgate-AX"' | csreq -r- -b "$D/ax-req.bin" || exit 1
HEX=$(xxd -p "$D/ax-req.bin" | tr -d '\n'); rm -f "$D/ax-req.bin"
sudo -n sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
    "insert or replace into access values('kTCCServiceAccessibility','dev.mavergreen.dmgate-AX',0,1,1,X'$HEX')" || exit 1
