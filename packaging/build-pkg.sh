#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -eq 3 ] || { echo 'usage: build-pkg.sh BUILD_DIR VERSION PKG_OUT' >&2; exit 2; }
build=$1
version=$2
out=$3
repo="$(cd "$(dirname "$0")/.." && pwd)"
. "$repo/build/msc.sh"
product=darkmode
name="darkmode"
id="$(sh "$SHIPYARD_SCRIPTS/product-name.sh" identifier "$product")"
min="$(sed -n 's/^MIN=//p' "$repo/components/mip/version")"
case "$min" in [0-9]*) ;; *) echo "build-pkg: components/mip/version has no MIN" >&2; exit 1 ;; esac
work="$(mktemp -d "${TMPDIR:-/tmp}/darkmode-pkg.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
archive="$(dirname "$out")/$product-$version-macos-x86_64.tar.gz"
# spec: shipyard SKILL.md "Standalone archive" -- the archive first: the switch, and the MIP bundle to
#       copy into /usr/share/mip/Bundles by hand; the pkg's root is derived from it
standalone="$work/standalone"
tree="$standalone/usr/local/mavergreen/$product"
mkdir -p "$tree/bin" "$tree/share/$product" "$work/scripts" "$work/libexec/mavergreen"
cp "$build/darkmode" "$tree/bin/darkmode"
COPYFILE_DISABLE=1 cp -Rp "$build/DarkMode.bundle" "$tree/share/$product/DarkMode.bundle"
find "$standalone" -name '._*' -exec rm -f {} + 2>/dev/null || true
sh "$SHIPYARD_SCRIPTS/stage_standalone.sh" "$standalone" "$product" "$version" x86_64 "$work/$(basename "$archive")"
# the root hooks carry packaging/sessions.sh after their first line
with_sessions() { sed -n 1p "$1"; cat "$repo/packaging/sessions.sh"; sed 1d "$1"; }
with_sessions "$repo/packaging/pre-uninstall" > "$work/libexec/mavergreen/pre-uninstall"
chmod 755 "$work/libexec/mavergreen/pre-uninstall"
# Dark Mode.app is the pkg's alone: its LaunchAgent starts it by its installed path
COPYFILE_DISABLE=1 cp -Rp "$build/Dark Mode.app" "$work/libexec/Dark Mode.app"
find "$work/libexec" -name '._*' -exec rm -f {} + 2>/dev/null || true
root="$work/root"
sh "$SHIPYARD_SCRIPTS/stage_pkg_from_archive.sh" --repo "$repo" \
  --pkg-only "$work/libexec/mavergreen=libexec/mavergreen" \
  --pkg-only "$work/libexec/Dark Mode.app=libexec/Dark Mode.app" \
  "$work/$(basename "$archive")" "$repo/packaging/$product.standalone-bundled" "$root"
# platform: launchd starts per-user agents only from a LaunchAgents directory; the postinstall loads it
mkdir -p "$root/Library/LaunchAgents"
cp "$repo/packaging/dev.mavergreen.darkmode.helper.plist" "$root/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist"
chmod 644 "$root/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist"
# platform: MIP loads plugins only from /usr/share/mip/Bundles (INGREDIENTS.md's install-path deviation)
mkdir -p "$root/usr/share/mip/Bundles"
COPYFILE_DISABLE=1 cp -Rp "$build/DarkMode.bundle" "$root/usr/share/mip/Bundles/DarkMode.bundle"
sed "s/@MIP_MIN@/$min/g" "$repo/packaging/hooks/preinstall" > "$work/preinstall-hook"
with_sessions "$repo/packaging/hooks/postinstall" | sed "s/@MIP_MIN@/$min/g" > "$work/postinstall-hook"
find "$root" -name '._*' -exec rm -f {} + 2>/dev/null || true
sh "$SHIPYARD_SCRIPTS/stage_product.sh" --stage "$root" --product "$product" --name "$name" \
  --version "$version" --scripts-out "$work/scripts" --updater-app "$build/$product-updater.app" \
  --preinstall-hook "$work/preinstall-hook" --postinstall-hook "$work/postinstall-hook"
find "$root" -name '._*' -exec rm -f {} + 2>/dev/null || true
sh "$SHIPYARD_SCRIPTS/build_component_pkg.sh" --root "$root" --identifier "$id" \
  --version "$version" --install-location / --scripts "$work/scripts" --out "$work/component.pkg"
sh "$SHIPYARD_SCRIPTS/set_install_floor.sh" --identifier "$id" --title "darkmode for Mavericks" \
  --component "$work/component.pkg" --out "$work/product.pkg" --host-arch x86_64 --min-os 10.9.5 --require-scripts
mv "$work/$(basename "$archive")" "$archive"
mv "$work/product.pkg" "$out"
