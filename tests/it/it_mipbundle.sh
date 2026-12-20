#!/bin/sh
# platform: macOS-only -- reads the bundle with PlistBuddy
# mipbundle.sh turns darkmode.dylib + targets.conf into a MIP bundle.
# block: lines -> MIPExcludedBundleNames (always wins in MIP's loader).
# allow: lines -> MIPBundleNames (whitelist); none -> MIPUseBlacklistMode (global).
# Last line: MIPBUNDLE OK / MIPBUNDLE FAIL.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d /tmp/it_mipbundle.XXXXXX)
fail=0
expect() { if [ "$2" = "$3" ]; then printf '%-60s ok\n' "$1"; else printf '%-60s FAIL (got "%s", want "%s")\n' "$1" "$2" "$3"; fail=1; fi; }
key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null | tr -d ' ' | tr '\n' ' ' | sed 's/ *$//'; }

printf 'fake dylib' > "$T/darkmode.dylib"
cat > "$T/allow.conf" <<EOF
# comment
block: com.apple.loginwindow
block: com.apple.dock

allow: com.apple.TextEdit   # trailing comment
allow: com.apple.finder
EOF
grep -v '^allow:' "$T/allow.conf" > "$T/global.conf"

sh "$DIR/mipbundle.sh" "$T/darkmode.dylib" "$T/allow.conf" "$T/A.bundle" >/dev/null
expect "allow: executable is the dylib" "$(cat "$T/A.bundle/Contents/MacOS/darkmode" 2>/dev/null)" "fake dylib"
expect "allow: CFBundleExecutable" "$(key "$T/A.bundle" CFBundleExecutable)" "darkmode"
expect "allow: block list excluded" "$(key "$T/A.bundle" MIPExcludedBundleNames)" "Array{ com.apple.loginwindow com.apple.dock }"
expect "allow: allow list is the whitelist" "$(key "$T/A.bundle" MIPBundleNames)" "Array{ com.apple.TextEdit com.apple.finder }"
expect "allow: not blacklist mode" "$(key "$T/A.bundle" MIPUseBlacklistMode)" "false"
expect "allow: loads into GC apps" "$(key "$T/A.bundle" MIPSupportsGC)" "true"

sh "$DIR/mipbundle.sh" "$T/darkmode.dylib" "$T/global.conf" "$T/G.bundle" >/dev/null
expect "global: block list excluded" "$(key "$T/G.bundle" MIPExcludedBundleNames)" "Array{ com.apple.loginwindow com.apple.dock }"
expect "global: blacklist mode" "$(key "$T/G.bundle" MIPUseBlacklistMode)" "true"
expect "global: nothing else ignored" "$(key "$T/G.bundle" MIPBundleNames)" "Array{ }"
# the System Events dictionary: a bundle of its own, the sdef as its scripting definition
expect "systemevents: OSAScriptingDefinition" "$(key "$T/G.bundle/Contents/Resources/SystemEvents.bundle" OSAScriptingDefinition)" "DarkMode.sdef"
expect "systemevents: the sdef is the source's" "$(cmp -s "$DIR/resources/darkmode-systemevents.sdef" "$T/G.bundle/Contents/Resources/SystemEvents.bundle/Contents/Resources/DarkMode.sdef" && echo same)" "same"

# with a proof dir: the records' parameters in Resources/fixes.plist
mkdir -p "$T/proof/apps"
cat > "$T/proof/fixes.json" <<EOF
{"schema": 1, "fixes": [{"id": "dm.appviews.fixed-getter.v1", "kinds": [], "scope": "app",
 "params": ["class", "getter", "role"], "catalogue": [], "module": "ds_appviews.c"}]}
EOF
cat > "$T/proof/apps/com.example.app.json" <<EOF
{"schema": 1, "bundle_id": "com.example.app", "name": "X", "kind": "app", "proven": null, "analyzer": null,
 "fixes": {"dm.appviews.fixed-getter.v1": [{"class": "FixtureView", "getter": "backgroundColor", "role": "adaptive"}]},
 "findings": [], "driven": null, "verdict": "unproven", "date": "2026-11-29"}
EOF
sh "$DIR/mipbundle.sh" "$T/darkmode.dylib" "$T/allow.conf" "$T/P.bundle" "$T/proof" >/dev/null
expect "proof: the fixture's class in fixes.plist" \
    "$(/usr/libexec/PlistBuddy -c "Print :com.example.app:dm.appviews.fixed-getter.v1:0:class" "$T/P.bundle/Contents/Resources/fixes.plist" 2>&1)" "FixtureView"
expect "no proof dir: no fixes.plist" "$(ls "$T/A.bundle/Contents/Resources/fixes.plist" 2>/dev/null)" ""

rm -rf "$T"
if [ $fail = 0 ]; then echo "MIPBUNDLE OK"; else echo "MIPBUNDLE FAIL"; exit 1; fi
