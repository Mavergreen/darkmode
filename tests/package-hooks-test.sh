#!/bin/sh
# platform: host-agnostic
# tests/package-hooks-test.sh — the package's hooks against fake roots. stage_product.sh embeds
# each hook in its generated script, where ROOT is the target volume without its trailing slash;
# build-pkg.sh fills in @MIP_MIN@ from components/mip/version and puts packaging/sessions.sh after
# the first line of postinstall and pre-uninstall, and so does this test.
# DM_HOOK_BIN puts stubs before the system's tools (stat, ps, id, launchctl, chroot, pgrep, pkill,
# darkmode; rm too, where pre-uninstall runs against /). They log to $T/log what ran and as whom:
#   DM_LIVE=1          stat says the fake root is the boot volume (the hooks touch sessions only there)
#   DM_CONSOLE         the console user's name and uid ("root 0" at the login window)
#   $T/ps              the process list ps prints: "pid uid command"
#   DM_LOAD_FAILS=1    launchctl load fails
#   DM_SW_FAILS=UID    the switch fails when run as UID
#   DM_HELPER_LEFT=UID pgrep finds UID's helper still running
# id gives uid N the gid 1000+N, so each session's pid, uid and gid are seen to belong together.
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/dm-hooks.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok - $1"; }
bad() { echo "not ok - $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/    /'; fail=1; }
MIN=2026.12.08
hook() {   # hook <name>: the hook as the package carries it, at $T/<name>.sh
    case "$1" in pre-uninstall) f=$REPO/packaging/$1 ;; *) f=$REPO/packaging/hooks/$1 ;; esac
    [ -f "$f" ] || { echo "no $f" >&2; return 1; }
    case "$1" in
        preinstall) cat "$f" ;;
        *) sed -n 1p "$f"; cat "$REPO/packaging/sessions.sh"; sed 1d "$f" ;;
    esac | sed "s/@MIP_MIN@/$MIN/g" > "$T/$1.sh"
}
root() {   # root <dir> [with-mip]: a fake target volume
    mkdir -p "$1/usr/share/mip/Bundles"
    [ "${2:-}" != with-mip ] || : > "$1/usr/share/mip/loader.dylib"
}
S=$T/stubs; mkdir -p "$S"
stub() {   # stub <name> <body>: a logging stand-in for a system tool
    { echo '#!/bin/sh'; printf '%s\n' "$2"; } > "$S/$1"; chmod +x "$S/$1"
}
stub stat 'case "$2" in
  %Su) echo "${DM_CONSOLE% *}" ;;
  %u) echo "${DM_CONSOLE#* }" ;;
  %d) if [ "${DM_LIVE:-}" = 1 ] || [ "$3" = / ]; then echo 1; else echo 2; fi ;;
  *) echo "stat stub: $*" >&2; exit 64 ;;
esac'
stub ps 'cat "$DM_T/ps" 2>/dev/null; exit 0'
stub id '[ "$1" = -g ] || { echo "id stub: $*" >&2; exit 64; }; echo $((1000 + $2))'
stub launchctl 'echo "launchctl[${DM_AS:-root}] $*" >> "$DM_T/log"
case "$1" in
  bsexec) shift 2; exec "$@" ;;
  load) [ "${DM_LOAD_FAILS:-}" != 1 ] ;;
esac'
stub chroot '[ "$1" = -u ] && [ "$3" = -g ] && [ "$5" = / ] || { echo "chroot stub: $*" >&2; exit 64; }
DM_AS=$2:$4; export DM_AS; shift 5; exec "$@"'
stub pgrep 'echo "pgrep $*" >> "$DM_T/log"; [ "$1" = -u ] && [ "$2" = "${DM_HELPER_LEFT:-}" ]'
stub pkill 'echo "pkill $*" >> "$DM_T/log"'
stub darkmode 'echo "darkmode[${DM_AS:-root}] $*" >> "$DM_T/log"; [ "${DM_AS%%:*}" != "${DM_SW_FAILS:-}" ]'
RS=$T/rootstubs; cp -R "$S" "$RS"
printf '#!/bin/sh\necho "rm $*" >> "$DM_T/log"\n' > "$RS/rm"; chmod +x "$RS/rm"
DM_T=$T; export DM_T DM_LIVE DM_CONSOLE DM_LOAD_FAILS DM_SW_FAILS DM_HELPER_LEFT
sessions() {   # sessions <pid:uid>...: the loginwindows ps lists, beside a root one and another process;
               # and the stubs back to their defaults: not the boot volume, the login window, all works
    DM_LIVE= DM_CONSOLE="root 0" DM_LOAD_FAILS= DM_SW_FAILS= DM_HELPER_LEFT=
    : > "$T/ps"; : > "$T/log"
    echo "   60     0 /System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow" >> "$T/ps"
    for s in "$@"; do
        echo "  ${s%:*}   ${s#*:} /System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow" >> "$T/ps"
        echo "  9${s%:*}   ${s#*:} /System/Library/CoreServices/Dock.app/Contents/MacOS/Dock" >> "$T/ps"
    done
}
run() {    # run <hook> <root> [receipt]: ROOT and the stand-in receipt, as the generated script has them
    ( ROOT=$2; DARKMODE_MIP_RECEIPT_VERSION=${3:-}; DM_HOOK_BIN=$S
      export DARKMODE_MIP_RECEIPT_VERSION DM_HOOK_BIN; . "$T/$1.sh" ) > "$T/out" 2> "$T/err"
}
uninstall() {   # uninstall <root> [<stubs>]: pre-uninstall as `mavergreen uninstall` runs it
    MAVERGREEN_ROOT=$1 DM_HOOK_BIN=${2:-$S} /bin/sh "$T/pre-uninstall.sh" > "$T/out" 2> "$T/err"
}
in_order() {   # in_order <line>...: each whole line is in $T/log, after the one before it
    printf '%s\n' "$@" > "$T/want"
    awk 'NR == FNR { w[++n] = $0; next } !k { k = 1 } k <= n && $0 == w[k] { k++ } END { exit !(k > n) }' "$T/want" "$T/log"
}
snapshot() { (cd "$1" && find . | sort); }
H="/usr/local/mavergreen/darkmode/libexec/Dark Mode.app/Contents/MacOS/Dark Mode"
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
sessions 101:501 102:502; DM_LIVE=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   in_order "launchctl[root] bsexec 101 chroot -u 501 -g 1501 / $S/darkmode dark" "darkmode[501:1501] dark" &&
   [ "$(grep -c '^darkmode' "$T/log")" = 1 ] &&
   [ ! -e "$R/Library/Application Support/DarkMode" ] && [ -d "$R/Library/Application Support" ]
then ok "migrates_dark_file"; else bad "migrates_dark_file" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# migration_failure_is_not_fatal: the user is told how to choose Dark, and the file goes all the same
R=$T/r7f; root "$R" with-mip; mkdir -p "$R/Library/Application Support/DarkMode"; echo dark > "$R/Library/Application Support/DarkMode/mode"
sessions 101:501; DM_LIVE=1 DM_CONSOLE="alice 501" DM_SW_FAILS=501
if hook postinstall && run postinstall "$R" && grep -q '^darkmode\[501:1501\] dark$' "$T/log" &&
   grep -qx 'darkmode: could not keep alice in dark mode; choose Dark in System Preferences > General' "$T/err" &&
   [ ! -e "$R/Library/Application Support/DarkMode" ]
then ok "migration_failure_is_not_fatal"; else bad "migration_failure_is_not_fatal" "$(cat "$T/log" "$T/out" "$T/err")"; fi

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

# agent_loads_for_each_user: each logged-in user's session, by its own loginwindow (not the login
# window's), gets the helper, stopped first so an upgrade runs the new one; then the closing word
R=$T/r10; root "$R" with-mip; A="$R/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist"
sessions 101:501 102:502; DM_LIVE=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   in_order "launchctl[root] bsexec 101 chroot -u 501 -g 1501 / launchctl unload -S Aqua $A" "pgrep -u 501 -f $H" \
            "launchctl[root] bsexec 101 chroot -u 501 -g 1501 / launchctl load -S Aqua $A" "launchctl[501:1501] load -S Aqua $A" &&
   in_order "launchctl[root] bsexec 102 chroot -u 502 -g 1502 / launchctl unload -S Aqua $A" "pgrep -u 502 -f $H" \
            "launchctl[root] bsexec 102 chroot -u 502 -g 1502 / launchctl load -S Aqua $A" "launchctl[502:1502] load -S Aqua $A" &&
   [ "$(grep -c '^launchctl\[root\] bsexec' "$T/log")" = 4 ] && ! grep -q '^pkill' "$T/log" &&
   grep -qx 'Apps already open pick up the new payload when next launched' "$T/out"
then ok "agent_loads_for_each_user"; else bad "agent_loads_for_each_user" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# agent_load_failure_is_not_fatal: the helper starts at the next login anyway
R=$T/r11; root "$R" with-mip
sessions 101:501; DM_LIVE=1 DM_LOAD_FAILS=1 DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" &&
   grep -qx 'darkmode: Dark Mode.app did not start for user 501 now; it starts at the next login' "$T/err"
then ok "agent_load_failure_is_not_fatal"; else bad "agent_load_failure_is_not_fatal" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# other_volume_leaves_sessions_alone: an install to another volume changes no one's running session
R=$T/r12; root "$R" with-mip; mkdir -p "$R/Library/Application Support/DarkMode"; echo dark > "$R/Library/Application Support/DarkMode/mode"
sessions 101:501; DM_CONSOLE="alice 501"
if hook postinstall && run postinstall "$R" && [ ! -s "$T/log" ] && [ ! -e "$R/Library/Application Support/DarkMode" ]
then ok "other_volume_leaves_sessions_alone"; else bad "other_volume_leaves_sessions_alone" "$(cat "$T/log" "$T/out" "$T/err")"; fi

# pre_uninstall_other_root: a tree under another root leaves the running system alone
sessions 101:501
if hook pre-uninstall && uninstall "$T/elsewhere" && [ ! -s "$T/log" ]
then ok "pre_uninstall_other_root"; else bad "pre_uninstall_other_root" "$(cat "$T/log" "$T/err")"; fi

# pre_uninstall_removes_support_dir: the dev install's world-writable mode directory goes with the package
E=$T/gone; mkdir -p "$E/Library/Application Support/DarkMode"; echo dark > "$E/Library/Application Support/DarkMode/mode"
if hook pre-uninstall && uninstall "$E" && [ ! -e "$E/Library/Application Support/DarkMode" ] && [ -d "$E/Library/Application Support" ]
then ok "pre_uninstall_removes_support_dir"; else bad "pre_uninstall_removes_support_dir" "$(cat "$T/err")"; fi

# On /, rm is stubbed too, so these remove nothing of the running system's.
A=/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist
RM="rm -rf /Library/Application Support/DarkMode"
on_root() { [ -x "$RS/rm" ] && [ "$(PATH=$RS:/usr/bin:/bin command -v rm)" = "$RS/rm" ] && uninstall / "$RS"; }
light_after_stop() {   # light_after_stop <pid> <uid>: that user's helper stopped, then their mode light, before removal
    in_order "launchctl[root] bsexec $1 chroot -u $2 -g $((1000 + $2)) / launchctl unload -S Aqua $A" \
             "launchctl[root] bsexec $1 chroot -u $2 -g $((1000 + $2)) / $RS/darkmode light" "darkmode[$2:$((1000 + $2))] light" "$RM"
}

# pre_uninstall_lights_every_user: on /, each logged-in user's helper stops and then their mode goes
# light, each in their own session, before anything is removed
sessions 101:501 102:502
if hook pre-uninstall && on_root && light_after_stop 101 501 && light_after_stop 102 502 &&
   [ "$(grep '^darkmode' "$T/log" | sort -u | wc -l | tr -d ' ')" = 2 ] && [ "$(grep -c '^darkmode' "$T/log")" = 2 ] &&
   ! grep -q '^launchctl\[root\] bsexec 60 ' "$T/log" && ! grep -q '^pkill' "$T/log"
then ok "pre_uninstall_lights_every_user"; else bad "pre_uninstall_lights_every_user" "$(cat "$T/log" "$T/err")"; fi

# pre_uninstall_light_failure_is_not_fatal: that user is told how to go light; the others still are, and removal happens
sessions 101:501 102:502; DM_SW_FAILS=501
if hook pre-uninstall && on_root && light_after_stop 102 502 && grep -qx "$RM" "$T/log" &&
   grep -qx 'darkmode: could not switch user 501 back to light; as them: defaults delete -g AppleInterfaceStyle' "$T/err" &&
   ! grep -q 'user 502' "$T/err"
then ok "pre_uninstall_light_failure_is_not_fatal"; else bad "pre_uninstall_light_failure_is_not_fatal" "$(cat "$T/log" "$T/err")"; fi

# pre_uninstall_stops_a_helper_left_running: a helper the unload left running has its job removed and is killed
sessions 101:501 102:502; DM_HELPER_LEFT=501
if hook pre-uninstall && on_root &&
   in_order "launchctl[501:1501] unload -S Aqua $A" "pgrep -u 501 -f $H" "launchctl[501:1501] remove dev.mavergreen.darkmode.helper" \
            "pkill -u 501 -f $H" "darkmode[501:1501] light" "$RM" &&
   [ "$(grep -c '^pkill' "$T/log")" = 1 ] && light_after_stop 102 502
then ok "pre_uninstall_stops_a_helper_left_running"; else bad "pre_uninstall_stops_a_helper_left_running" "$(cat "$T/log" "$T/err")"; fi

if [ $fail = 0 ]; then echo "PACKAGE-HOOKS OK"; else echo "PACKAGE-HOOKS FAIL"; exit 1; fi
