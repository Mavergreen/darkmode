#!/bin/sh
# platform: host-agnostic
# usage: mipbundle.sh <darkmode.dylib> <targets.conf> <out.bundle> [<proof-dir>]
# With a proof dir, Contents/Resources/fixes.plist holds every record's fix parameters
# (proof/records params; $RECORDS names the tool, default proof/records beside this script).
# Packages the payload as a MIP bundle (https://github.com/Wowfunhappy/MIP).
# The bundle's filter keys come from targets.conf:
#   block: lines -> MIPExcludedBundleNames (MIP never loads us there, whatever else matches)
#   allow: lines -> MIPBundleNames, a whitelist; with no allow: lines,
#                   MIPUseBlacklistMode and an empty MIPBundleNames load us everywhere else.
# MIPSupportsGC: the payload is pure C with no __objc_imageinfo (the Makefile checks).
# Contents/Resources/SystemEvents.bundle: resources/darkmode-systemevents.sdef as its scripting
# definition (DarkMode.sdef, named by OSAScriptingDefinition), for the payload in System Events to load
# with the public -[NSScriptSuiteRegistry loadSuitesFromBundle:]. A bundle of its own, with no
# executable and never loaded, so no other app's registry finds it among its loaded bundles.
set -e
SDEF=$(dirname "$0")/resources/darkmode-systemevents.sdef
[ -f "$SDEF" ] || { echo "$0: no $SDEF" >&2; exit 2; }
DYLIB=$1; CONF=$2; OUT=$3; PROOF=${4:-}
[ -f "$DYLIB" ] && [ -f "$CONF" ] && [ -n "$OUT" ] || { echo "usage: $0 <dylib> <targets.conf> <out.bundle>" >&2; exit 2; }

ids() {   # ids <kind>: the bundle ids on "<kind>:" lines, comments stripped
    sed -e 's/#.*//' "$CONF" | awk -v k="$1:" '$1 == k && $2 != "" { print $2 }'
}
array() { for id in $(ids "$1"); do printf '\t\t<string>%s</string>\n' "$id"; done; }

if [ -n "$(ids allow)" ]; then BLACKLIST=false; NAMES=$(array allow); else BLACKLIST=true; NAMES=; fi

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"
cp "$DYLIB" "$OUT/Contents/MacOS/darkmode"
if [ -n "$PROOF" ]; then
    mkdir -p "$OUT/Contents/Resources"
    "${RECORDS:-$(dirname "$0")/proof/records}" params "$PROOF" "$OUT/Contents/Resources/fixes.plist"
fi
cat > "$OUT/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>dev.mavergreen.darkmode.payload</string>
	<key>CFBundleExecutable</key>
	<string>darkmode</string>
	<key>CFBundlePackageType</key>
	<string>BNDL</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>MIPSupportsGC</key>
	<true/>
	<key>MIPUseBlacklistMode</key>
	<$BLACKLIST/>
	<key>MIPBundleNames</key>
	<array>
$NAMES
	</array>
	<key>MIPExcludedBundleNames</key>
	<array>
$(array block)
	</array>
</dict>
</plist>
EOF
SE=$OUT/Contents/Resources/SystemEvents.bundle/Contents
mkdir -p "$SE/Resources"
cp "$SDEF" "$SE/Resources/DarkMode.sdef"
cat > "$SE/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>dev.mavergreen.darkmode.payload.systemevents</string>
	<key>CFBundlePackageType</key>
	<string>BNDL</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>OSAScriptingDefinition</key>
	<string>DarkMode.sdef</string>
</dict>
</plist>
EOF
echo "$OUT"
