#!/bin/sh
# platform: host-agnostic
# tests/package-hooks-test.sh — the package's hooks against fake roots. stage_product.sh embeds
# each hook in its generated script, where ROOT is the target volume without its trailing slash;
# build-pkg.sh fills in @MIP_MIN@ from components/mip/version, and so does this test.
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/dm-hooks.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok - $1"; }
bad() { echo "not ok - $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/    /'; fail=1; }
MIN=2026.12.08
hook() {   # hook <name>: the hook as the package carries it
    [ -f "$REPO/packaging/hooks/$1" ] || { echo "no packaging/hooks/$1" >&2; return 1; }
    sed "s/@MIP_MIN@/$MIN/g" "$REPO/packaging/hooks/$1" > "$T/$1.sh"
}
root() {   # root <dir> [with-mip]: a fake target volume
    mkdir -p "$1/usr/share/mip/Bundles"
    [ "${2:-}" != with-mip ] || : > "$1/usr/share/mip/loader.dylib"
}
run() {    # run <hook> <root> [receipt]: ROOT and the stand-in receipt, as the generated script has them
    ( ROOT=$2; DARKMODE_MIP_RECEIPT_VERSION=${3:-}; export DARKMODE_MIP_RECEIPT_VERSION; . "$T/$1.sh" ) > "$T/out" 2> "$T/err"
}
snapshot() { (cd "$1" && find . | sort); }

# hooks_refuse_no_mip
R=$T/r1; root "$R"; before=$(snapshot "$R")
if hook preinstall && ! run preinstall "$R" 2026.12.08 && grep -q 'mavericksforever.com' "$T/err" && [ "$(snapshot "$R")" = "$before" ]
then ok "hooks_refuse_no_mip"; else bad "hooks_refuse_no_mip" "$(cat "$T/err" 2>/dev/null)"; fi

# hooks_refuse_old_mip
R=$T/r2; root "$R" with-mip
if hook preinstall && ! run preinstall "$R" 2026.11.01 && grep -q '2026.11.01' "$T/err" && grep -q "$MIN" "$T/err"
then ok "hooks_refuse_old_mip"; else bad "hooks_refuse_old_mip" "$(cat "$T/err" 2>/dev/null)"; fi

# hooks_accept_newer_mip (a later month, an earlier day: compared field by field)
R=$T/r3; root "$R" with-mip
if hook preinstall && run preinstall "$R" 2027.01.02; then ok "hooks_accept_newer_mip"; else bad "hooks_accept_newer_mip" "$(cat "$T/err")"; fi

# hooks_replace_unmanaged_bundle
R=$T/r4; root "$R" with-mip; mkdir -p "$R/usr/share/mip/Bundles/DarkMode.bundle/Contents"; : > "$R/usr/share/mip/Bundles/DarkMode.bundle/Contents/stale"
if hook preinstall && run preinstall "$R" "$MIN" && [ ! -e "$R/usr/share/mip/Bundles/DarkMode.bundle" ]
then ok "hooks_replace_unmanaged_bundle"; else bad "hooks_replace_unmanaged_bundle" "$(cat "$T/err")"; fi

# hooks_warn_mip_disabled
R=$T/r5; root "$R" with-mip; : > "$R/usr/share/mip/disabled"
if hook postinstall && run postinstall "$R" && grep -q 'MIP is switched off (/usr/share/mip/disabled): darkmode will not load until it is on' "$T/out" "$T/err"
then ok "hooks_warn_mip_disabled"; else bad "hooks_warn_mip_disabled" "$(cat "$T/out" "$T/err" 2>/dev/null)"; fi

# hooks_quiet_when_on
R=$T/r6; root "$R" with-mip
if hook postinstall && run postinstall "$R" && ! grep -q 'MIP is switched off' "$T/out" "$T/err"
then ok "hooks_quiet_when_on"; else bad "hooks_quiet_when_on" "$(cat "$T/out" "$T/err" 2>/dev/null)"; fi

# hooks_make_support_dir: the switch's mode file, as install.sh made it (until the per-user switch)
if [ -d "$R/Library/Application Support/DarkMode" ] && [ "$(cat "$R/Library/Application Support/DarkMode/mode" 2>/dev/null)" = light ]
then ok "hooks_make_support_dir"; else bad "hooks_make_support_dir"; fi

# pre_uninstall_other_root: a tree under another root leaves the running system alone
if [ -f "$REPO/packaging/pre-uninstall" ] && MAVERGREEN_ROOT=$T/elsewhere PATH="$T/nobin" /bin/sh "$REPO/packaging/pre-uninstall"
then ok "pre_uninstall_other_root"; else bad "pre_uninstall_other_root"; fi

# pre_uninstall_removes_support_dir: the world-writable mode directory postinstall made goes with the package
E=$T/gone; mkdir -p "$E/Library/Application Support/DarkMode"; echo dark > "$E/Library/Application Support/DarkMode/mode"
if MAVERGREEN_ROOT=$E PATH="$T/nobin" /bin/sh "$REPO/packaging/pre-uninstall" && [ ! -e "$E/Library/Application Support/DarkMode" ] &&
   [ -d "$E/Library/Application Support" ]
then ok "pre_uninstall_removes_support_dir"; else bad "pre_uninstall_removes_support_dir"; fi

if [ $fail = 0 ]; then echo "PACKAGE-HOOKS OK"; else echo "PACKAGE-HOOKS FAIL"; exit 1; fi
