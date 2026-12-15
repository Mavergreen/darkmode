#!/bin/sh
# platform: host-agnostic
set -eu
pkg=${1:?usage: check.sh PKG VERSION}
version=${2:?usage: check.sh PKG VERSION}
[ -f "$pkg" ] || { echo "FAIL: package missing: $pkg" >&2; exit 1; }
repo="$(cd "$(dirname "$0")/../.." && pwd)"
. "$repo/build/msc.sh"
read_pkg="$SHIPYARD_SCRIPTS/pkg_read.sh"
product=darkmode
registry="$SHIPYARD_SCRIPTS/product-name.sh"
id="$(sh "$registry" identifier "$product")"
updater="$(sh "$registry" updater-app "$product")"
fail() { echo "FAIL: $1" >&2; exit 1; }
[ "$id" = dev.mavergreen.darkmode ] || fail "identifier is $id, not dev.mavergreen.darkmode"
[ "$(sh "$read_pkg" plist "$pkg" version)" = "$version" ] || fail "manifest version is not $version"
facts="$(sh "$read_pkg" facts "$pkg")"
printf '%s\n' "$facts" | grep -Fxq 'distribution os-version-min 10.9.5' || fail "the install floor is not 10.9.5"
work="$(mktemp -d "${TMPDIR:-/tmp}/darkmode-payload.XXXXXX")"
trap 'rm -rf "$work"' EXIT
sh "$read_pkg" payload "$pkg" "$id" "$work"
# the preinstall refuses a MIP older than components/mip/version's MIN, filled in at build time
sh "$read_pkg" expand "$pkg" "$work/expanded"
min="$(sed -n 's/^MIN=//p' "$repo/components/mip/version")"
pre="$(grep -l 'darkmode needs MIP' "$work"/expanded/*/Scripts/preinstall 2>/dev/null | head -1)"
[ -n "$pre" ] || fail "no component's preinstall checks for MIP"
! grep -q '@MIP_MIN@' "$pre" || fail "the preinstall still carries @MIP_MIN@"
grep -Fq "darkmode needs MIP $min or newer" "$pre" || fail "the preinstall's floor is not components/mip/version's MIN ($min)"
tree="$work/usr/local/mavergreen/$product"
bundle="$work/usr/share/mip/Bundles/DarkMode.bundle"
test -x "$tree/bin/darkmode" || fail "no executable bin/darkmode"
test -x "$tree/libexec/mavergreen/pre-uninstall" || fail "no executable libexec/mavergreen/pre-uninstall"
test -f "$bundle/Contents/Info.plist" || fail "no DarkMode.bundle where MIP loads plugins (/usr/share/mip/Bundles)"
payload="$bundle/Contents/MacOS/darkmode"
test -f "$payload" || fail "DarkMode.bundle has no Contents/MacOS/darkmode"
test -f "$work/${updater#/}/Contents/Info.plist" || fail "the updater $updater is missing"
# System Events' dark mode: the payload loads this sdef from its own sub-bundle (ds_sysevents.c)
se="$bundle/Contents/Resources/SystemEvents.bundle/Contents"
test -f "$se/Info.plist" || fail "DarkMode.bundle has no Contents/Resources/SystemEvents.bundle"
grep -A1 '<key>OSAScriptingDefinition</key>' "$se/Info.plist" | grep -q '<string>DarkMode.sdef</string>' ||
  fail "SystemEvents.bundle's OSAScriptingDefinition is not DarkMode.sdef"
cmp -s "$repo/resources/darkmode-systemevents.sdef" "$se/Resources/DarkMode.sdef" ||
  fail "SystemEvents.bundle's DarkMode.sdef is not resources/darkmode-systemevents.sdef"
# platform: System Preferences on 10.9 is garbage-collected; an __objc_imageinfo section in the
#           payload would mark it otherwise (build/gc-check.sh fails the build on the same)
if LC_ALL=C grep -q __objc_imageinfo "$payload"; then fail "the payload carries __objc_imageinfo"; fi
grep -q '<string>usr/share/mip/Bundles/DarkMode.bundle</string>' "$tree/mavergreen.plist" ||
  fail "the manifest's outside does not list usr/share/mip/Bundles/DarkMode.bundle"
# Dark Mode.app, started in each user's session by its LaunchAgent, which `mavergreen uninstall` removes
helper="$tree/libexec/Dark Mode.app/Contents/MacOS/Dark Mode"
test -x "$helper" || fail "no executable libexec/Dark Mode.app/Contents/MacOS/Dark Mode"
agent=Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist
test -f "$work/$agent" || fail "no $agent"
grep -q "<string>$agent</string>" "$tree/mavergreen.plist" || fail "the manifest's outside does not list $agent"
program="$(awk '/<key>ProgramArguments<\/key>/ { f = 1 } f && /<string>/ { sub(/.*<string>/, ""); sub(/<\/string>.*/, ""); print; exit }' "$work/$agent")"
case "$program" in /*) ;; *) fail "$agent's program is not an absolute path: '$program'" ;; esac
test -x "$work$program" || fail "$agent starts $program, which the package does not install"
for b in "$tree/bin/darkmode" "$payload" "$helper"; do
  slices="$(sh "$SHIPYARD_SCRIPTS/macho-slices.sh" "$b")" || fail "$b is not Mach-O"
  [ "$(printf '%s\n' "$slices" | awk '{ print $1 }')" = x86_64 ] || fail "$b must be x86_64 alone, found: $slices"
done
archive="$(dirname "$pkg")/$product-$version-macos-x86_64.tar.gz"
sh "$SHIPYARD_SCRIPTS/check-standalone-archive.sh" --repo "$repo" "$archive"
mkdir "$work/archive"
tar -xzf "$archive" -C "$work/archive"
cmp "$work/archive/$product-$version/bin/darkmode" "$tree/bin/darkmode" || fail "the archive's darkmode differs from the pkg's"
cmp "$work/archive/$product-$version/share/$product/DarkMode.bundle/Contents/MacOS/darkmode" "$payload" ||
  fail "the archive's payload differs from the one the pkg puts in /usr/share/mip/Bundles"
cmp -s "$work/archive/$product-$version/share/$product/DarkMode.bundle/Contents/Resources/SystemEvents.bundle/Contents/Resources/DarkMode.sdef" \
  "$se/Resources/DarkMode.sdef" || fail "the archive's System Events sdef differs from the pkg's"
echo "PASS: $pkg"
