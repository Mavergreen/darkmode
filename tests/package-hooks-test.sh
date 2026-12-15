#!/bin/sh
# platform: host-agnostic
# tests/package-hooks-test.sh — the package's hooks against fake roots. stage_product.sh embeds
# each hook in its generated script, where ROOT is the target volume without its trailing slash;
# build-pkg.sh fills in @MIP_MIN@ from components/mip/version, and so does this test.
# The hooks reach the running system through stubs first on PATH (stat, ps, id, launchctl, chroot,
# darkmode; rm too, where pre-uninstall runs against /), which log to $T/log what ran and as whom:
#   DM_LIVE=1        stat says the fake root is the boot volume (the hooks touch sessions only there)
#   DM_CONSOLE       the console user's name and uid ("root 0" at the login window)
#   $T/ps            the process list ps prints: "pid uid command"
#   DM_LOAD_FAILS=1  launchctl load fails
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
S=$T/stubs; mkdir -p "$S" "$T/rmstub"
stub() {   # stub <dir> <name> <body>: a logging stand-in for a system tool
    { echo '#!/bin/sh'; printf '%s\n' "$3"; } > "$1/$2"; chmod +x "$1/$2"
}
stub "$S" stat 'case "$2" in
  %Su) echo "${DM_CONSOLE% *}" ;;
  %u) echo "${DM_CONSOLE#* }" ;;
  %d) if [ "${DM_LIVE:-}" = 1 ] || [ "$3" = / ]; then echo 1; else echo 2; fi ;;
  *) echo "stat stub: $*" >&2; exit 64 ;;
esac'
stub "$S" ps 'cat "$DM_T/ps" 2>/dev/null; exit 0'
stub "$S" id '[ "$1" = -g ] || { echo "id stub: $*" >&2; exit 64; }; echo 20'
stub "$S" launchctl 'echo "launchctl[${DM_AS:-root}] $*" >> "$DM_T/log"
case "$1" in
  bsexec) shift 2; exec "$@" ;;
  load) [ "${DM_LOAD_FAILS:-}" != 1 ] ;;
esac'
stub "$S" chroot '[ "$1" = -u ] && [ "$3" = -g ] && [ "$5" = / ] || { echo "chroot stub: $*" >&2; exit 64; }
DM_AS=$2:$4; export DM_AS; shift 5; exec "$@"'
stub "$S" darkmode 'echo "darkmode[${DM_AS:-root}] $*" >> "$DM_T/log"'
stub "$T/rmstub" rm 'echo "rm $*" >> "$DM_T/log"'
DM_T=$T; export DM_T DM_LIVE DM_CONSOLE DM_LOAD_FAILS
sessions() {   # sessions <pid:uid>...: the loginwindows ps lists, beside a root one and another process;
               # and the stubs back to their defaults: not the boot volume, the login window, loads work
    DM_LIVE= DM_CONSOLE="root 0" DM_LOAD_FAILS=
    : > "$T/ps"; : > "$T/log"
    echo "   60     0 /System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow" >> "$T/ps"
    for s in "$@"; do
        echo "  ${s%:*}   ${s#*:} /System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow" >> "$T/ps"
        echo "  9${s%:*}   ${s#*:} /System/Library/CoreServices/Dock.app/Contents/MacOS/Dock" >> "$T/ps"
    done
}
run() {    # run <hook> <root> [receipt]: ROOT and the stand-in receipt, as the generated script has them
    ( ROOT=$2; DARKMODE_MIP_RECEIPT_VERSION=${3:-}; export DARKMODE_MIP_RECEIPT_VERSION; PATH=$S:$PATH; . "$T/$1.sh" ) > "$T/out" 2> "$T/err"
}
snapshot() { (cd "$1" && find . | sort); }
sessions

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

# migrates_dark_file: install.sh's machine-wide dark becomes the console user's own, and the file goes
R=$T/r7; root "$R" with-mip; mkdir -p "$R/Library/Application Support/DarkMode"; echo dark > "$R/Library/Application Support/DarkMode/mode"
sessions 101:501; DM_LIVE=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   grep -qx 'darkmode\[501:20\] dark' "$T/log" && grep -qx 'launchctl\[root\] bsexec 101 chroot -u 501 -g 20 / .*darkmode dark' "$T/log" &&
   [ ! -e "$R/Library/Application Support/DarkMode" ] && [ -d "$R/Library/Application Support" ]
then ok "migrates_dark_file"; else bad "migrates_dark_file" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# light_file_just_removed: light is everyone's default already, so the switch is not run
R=$T/r8; root "$R" with-mip; mkdir -p "$R/Library/Application Support/DarkMode"; echo light > "$R/Library/Application Support/DarkMode/mode"
sessions 101:501; DM_LIVE=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   ! grep -q '^darkmode' "$T/log" && [ ! -e "$R/Library/Application Support/DarkMode" ]
then ok "light_file_just_removed"; else bad "light_file_just_removed" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# dark_file_at_login_window: no one to carry dark over to; the file goes all the same
R=$T/r9; root "$R" with-mip; mkdir -p "$R/Library/Application Support/DarkMode"; echo dark > "$R/Library/Application Support/DarkMode/mode"
sessions; DM_LIVE=1
if hook postinstall && run postinstall "$R" && ! grep -q '^darkmode' "$T/log" && [ ! -e "$R/Library/Application Support/DarkMode" ]
then ok "dark_file_at_login_window"; else bad "dark_file_at_login_window" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# agent_loads_for_each_user: every logged-in user's session (not the login window's) gets the helper,
# reloaded so an upgrade runs the new one; and the closing word on apps already open
R=$T/r10; root "$R" with-mip; A="$R/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist"
sessions 101:501 102:502; DM_LIVE=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   [ "$(grep -c "^launchctl\[50[12]:20\] load -S Aqua $A\$" "$T/log")" = 2 ] &&
   [ "$(grep -c "^launchctl\[50[12]:20\] unload -S Aqua $A\$" "$T/log")" = 2 ] &&
   ! grep -q '^launchctl\[root\] bsexec 60 ' "$T/log" &&
   grep -qx 'Apps already open pick up the new payload when next launched' "$T/out"
then ok "agent_loads_for_each_user"; else bad "agent_loads_for_each_user" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# agent_load_failure_is_not_fatal: the helper starts at the next login anyway
R=$T/r11; root "$R" with-mip
sessions 101:501; DM_LIVE=1 DM_LOAD_FAILS=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   grep -q 'starts at the next login' "$T/out" "$T/err"
then ok "agent_load_failure_is_not_fatal"; else bad "agent_load_failure_is_not_fatal" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# other_volume_leaves_sessions_alone: an install to another volume changes no one's running session
R=$T/r12; root "$R" with-mip; mkdir -p "$R/Library/Application Support/DarkMode"; echo dark > "$R/Library/Application Support/DarkMode/mode"
sessions 101:501; DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" && [ ! -s "$T/log" ] && [ ! -e "$R/Library/Application Support/DarkMode" ]
then ok "other_volume_leaves_sessions_alone"; else bad "other_volume_leaves_sessions_alone" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# pre_uninstall_other_root: a tree under another root leaves the running system alone
sessions 101:501
if [ -f "$REPO/packaging/pre-uninstall" ] && MAVERGREEN_ROOT=$T/elsewhere PATH="$S" /bin/sh "$REPO/packaging/pre-uninstall" && [ ! -s "$T/log" ]
then ok "pre_uninstall_other_root"; else bad "pre_uninstall_other_root" "$(cat "$T/log")"; fi

# pre_uninstall_removes_support_dir: the dev install's world-writable mode directory goes with the package
E=$T/gone; mkdir -p "$E/Library/Application Support/DarkMode"; echo dark > "$E/Library/Application Support/DarkMode/mode"
if MAVERGREEN_ROOT=$E PATH="$S" /bin/sh "$REPO/packaging/pre-uninstall" && [ ! -e "$E/Library/Application Support/DarkMode" ] &&
   [ -d "$E/Library/Application Support" ]
then ok "pre_uninstall_removes_support_dir"; else bad "pre_uninstall_removes_support_dir"; fi

# pre_uninstall_lights_every_user: on /, each logged-in user's helper stops and their mode goes light,
# before anything is removed. rm is stubbed too, so the test removes nothing of the running system's.
sessions 101:501 102:502
if [ "$(PATH="$T/rmstub:$S:$PATH" command -v rm)" != "$T/rmstub/rm" ]; then bad "pre_uninstall_lights_every_user" "rm is not stubbed; not run"
elif MAVERGREEN_ROOT=/ PATH="$T/rmstub:$S:$PATH" /bin/sh "$REPO/packaging/pre-uninstall" &&
   [ "$(grep -c '^darkmode\[50[12]:20\] light$' "$T/log")" = 2 ] &&
   [ "$(grep -c '^launchctl\[50[12]:20\] unload -S Aqua /Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist$' "$T/log")" = 2 ] &&
   [ "$(awk '/^darkmode/ { l = NR } /^rm / && !r { r = NR } END { print (l && r > l) }' "$T/log")" = 1 ] &&
   ! grep -q '^launchctl\[root\] bsexec 60 ' "$T/log"
then ok "pre_uninstall_lights_every_user"; else bad "pre_uninstall_lights_every_user" "$(cat "$T/log")"; fi

if [ $fail = 0 ]; then echo "PACKAGE-HOOKS OK"; else echo "PACKAGE-HOOKS FAIL"; exit 1; fi
