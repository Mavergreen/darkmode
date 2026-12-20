#!/bin/sh
# platform: macOS-only -- 10.9 VM, Aqua session
# tests/vm/toggle-test.sh <build-dir> — the one switch, per user: `darkmode` sets and reads
# Apple's keys in the running user's global preferences, tells everyone, and the payload follows.
# Needs the built darkmode, notelisten, menu-shown, winlum (given a pid), it_switch and
# DarkMode.bundle in <build-dir>, and passwordless sudo for the cases that make a user or install the
# bundle (those say SKIP without it). Leaves ShowInMenuBar, TryUnproven, the user's mode and Auto (restored through
# darkmode, so running apps hear it), MIP's state (on or off) and the installed bundle as it found them.
B=${1:-.}
DM=$B/darkmode NL=$B/notelisten WL=$B/winlum MS=$B/menu-shown
fail=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL - $1${2:+ ($2)}"; fail=1; }
skip() { echo "SKIP - $1 ($2)"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/toggle-test.XXXXXX") || exit 1
saved_style=$(defaults read -g AppleInterfaceStyle 2>/dev/null)
saved_auto=$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)
saved_menu=$(defaults read dev.mavergreen.darkmode ShowInMenuBar 2>/dev/null)
saved_unproven=$(defaults read dev.mavergreen.darkmode TryUnproven 2>/dev/null)
menu_touched=0
MIP=/usr/share/mip BUNDLE=$MIP/Bundles/DarkMode.bundle
if [ -e $MIP/disabled ]; then mip_was_off=1; else mip_was_off=0; fi
mip_touched=0 dmtest_made=0 te_pid=
cleanup() {
    [ -z "$te_pid" ] || kill "$te_pid" 2>/dev/null
    if [ $mip_touched = 1 ]; then
        sudo -n touch $MIP/disabled   # off while the bundle is swapped back
        sudo -n rm -rf "$BUNDLE" 2>/dev/null
        [ ! -d "$T/orig.bundle" ] || sudo -n cp -R "$T/orig.bundle" "$BUNDLE"
        [ $mip_was_off = 1 ] || sudo -n rm -f $MIP/disabled
    fi
    if [ $dmtest_made = 1 ]; then
        sudo -n dscl . -delete /Users/dmtest 2>/dev/null
        sudo -n rm -rf /Users/dmtest
    fi
    [ $menu_touched = 0 ] || "$MS" "${saved_menu:-unset}"
    if [ -z "$saved_unproven" ]; then defaults delete dev.mavergreen.darkmode TryUnproven 2>/dev/null
    elif [ "$saved_unproven" = 0 ]; then defaults write dev.mavergreen.darkmode TryUnproven -bool false
    else defaults write dev.mavergreen.darkmode TryUnproven -bool true; fi
    # through darkmode: it posts, so running apps follow rather than staying drawn as the test left them
    if [ "$saved_style" = Dark ]; then "$DM" dark; else "$DM" light; fi
    [ "$saved_auto" != 1 ] || "$DM" auto
    sudo -n rm -rf "$T" 2>/dev/null; rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
style() { defaults read -g AppleInterfaceStyle 2>/dev/null; }
auto() { defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null; }
have_sudo() { sudo -n true 2>/dev/null; }

"$DM" light
[ -z "$(style)" ] && ok "start light" || bad "start light"

# no_argument_is_usage: a bare `darkmode` is a mistake, not a question: the usage line, exit 2
msg=$("$DM" 2>&1 >/dev/null); st=$?
[ $st = 2 ] && [ "$msg" = "usage: darkmode dark|light|auto|toggle|status|unproven on|off|status" ] && ok no_argument_is_usage || bad no_argument_is_usage "exit $st, stderr '$msg'"

# dark_sets_key
"$DM" dark
[ "$(style)" = Dark ] && ok dark_sets_key || bad dark_sets_key "AppleInterfaceStyle is '$(style)'"

# light_deletes_key
"$DM" light
if style >/dev/null; then bad light_deletes_key "key is '$(style)'"; else ok light_deletes_key; fi

# auto_sets_flag
"$DM" auto
case $("$DM" status) in *" (auto)") a=1 ;; *) a=0 ;; esac
[ "$(auto)" = 1 ] && [ $a = 1 ] && ok auto_sets_flag || bad auto_sets_flag "flag '$(auto)', status '$("$DM" status)'"

# hand_choice_ends_auto
"$DM" dark
f=$(auto)
{ [ -z "$f" ] || [ "$f" = 0 ]; } && [ "$("$DM" status)" = dark ] && ok hand_choice_ends_auto || bad hand_choice_ends_auto "flag '$f', status '$("$DM" status)'"

# both_notifications
"$DM" light
"$NL" dev.mavergreen.darkmode.changed AppleInterfaceThemeChangedNotification 4 > "$T/notes" &
lp=$!
n=0; while ! grep -q ready "$T/notes" 2>/dev/null && [ $n -lt 20 ]; do sleep 0.1; n=$((n+1)); done
"$DM" dark
wait $lp
if grep -qx 'darwin dev.mavergreen.darkmode.changed' "$T/notes" && grep -qx 'distributed AppleInterfaceThemeChangedNotification' "$T/notes"; then
    ok both_notifications
else bad both_notifications "heard: $(tr '\n' ';' < "$T/notes")"; fi

# menu_checkbox_posts_ours_alone: showing or hiding the menu-bar item posts our note (the helper and
# the pane follow it), not Apple's theme note: no theme changed. ShowInMenuBar put back after.
menu_touched=1
"$NL" dev.mavergreen.darkmode.changed AppleInterfaceThemeChangedNotification 3 > "$T/notes2" &
lp=$!
n=0; while ! grep -q ready "$T/notes2" 2>/dev/null && [ $n -lt 20 ]; do sleep 0.1; n=$((n+1)); done
"$MS" 0
wait $lp
"$MS" "${saved_menu:-unset}"; menu_touched=0
if grep -qx 'darwin dev.mavergreen.darkmode.changed' "$T/notes2" && ! grep -q '^distributed' "$T/notes2"; then
    ok menu_checkbox_posts_ours_alone
else bad menu_checkbox_posts_ours_alone "heard: $(tr '\n' ';' < "$T/notes2")"; fi

# payload_follows: it_switch's modal case, where every switch is the setting alone (dm_set_mode: the
# preference and both notifications), the payload following by the notification. Not its timing case:
# the `switch` test holds that, and a 100 ms bound on 20 windows is load's to break, not the setting's.
"$DM" light
if out=$(cd "$B" && IT_CASE=modal sh gates/suite.sh ./it_switch 2>&1); then ok payload_follows; else bad payload_follows "$out"; fi

# sandboxed_follows: TextEdit with the payload, MIP on
# settle <dark|light>: TextEdit's body brightness, sampled every 0.2 s until it is that dark/light or
# 3 s have passed (the spec's bound); prints the last value
settle() {
    t0=$(date +%s); n=0
    while :; do
        v=$("$WL" "$te_pid")
        awk -v v="${v:-0.5}" -v w="$1" 'BEGIN{exit !((w == "dark" && v < 0.4) || (w == "light" && v > 0.6))}' && break
        n=$((n+1)); [ $n -lt 15 ] || break
        sleep 0.2
    done
    echo "$v"
}
sandboxed() {
    if ! have_sudo || [ ! -f $MIP/loader.dylib ] || [ ! -d "$B/DarkMode.bundle" ] || [ ! -d "$BUNDLE" ]; then
        skip sandboxed_follows "needs sudo, MIP, a built DarkMode.bundle and an installed one to put back"; return
    fi
    "$DM" light
    sudo -n cp -R "$BUNDLE" "$T/orig.bundle" || { bad sandboxed_follows "cannot save the installed bundle"; return; }
    mip_touched=1
    sudo -n rm -rf "$BUNDLE"; sudo -n cp -R "$B/DarkMode.bundle" "$BUNDLE"
    sudo -n rm -f $MIP/disabled
    echo hello > "$T/doc.txt"
    # a TextEdit of our own (-n), found as the one process that was not there before: another
    # session's TextEdit is neither measured nor quit
    before=$(pgrep -x TextEdit | tr '\n' ' ')
    open -n -a TextEdit "$T/doc.txt"
    n=0
    while [ $n -lt 50 ] && [ -z "$te_pid" ]; do
        for p in $(pgrep -x TextEdit); do case " $before" in *" $p "*) ;; *) te_pid=$p ;; esac; done
        n=$((n+1)); [ -n "$te_pid" ] || sleep 0.2
    done
    # its window, drawn light (the payload is in from launch): wait for that, up to 15 s
    l0=; n=0
    while [ $n -lt 50 ]; do
        l0=$("$WL" "${te_pid:-0}" 2>/dev/null)
        awk -v v="${l0:-0}" 'BEGIN{exit !(v > 0.6)}' && break
        n=$((n+1)); sleep 0.3
    done
    sleep 1   # the payload's listener is in the run loop by the first window; a beat more for the load
    "$DM" dark; l1=$(settle dark)
    "$DM" light; l2=$(settle light)
    [ -z "$te_pid" ] || kill "$te_pid" 2>/dev/null; te_pid=
    sleep 1
    sudo -n touch $MIP/disabled   # off while the bundle is swapped back
    sudo -n rm -rf "$BUNDLE"; sudo -n cp -R "$T/orig.bundle" "$BUNDLE"
    [ $mip_was_off = 1 ] || sudo -n rm -f $MIP/disabled
    mip_touched=0
    if awk -v a="${l0:-0}" -v b="${l1:-1}" -v c="${l2:-0}" 'BEGIN{exit !(a > 0.6 && b < 0.4 && c > 0.6)}'; then ok sandboxed_follows
    else bad sandboxed_follows "TextEdit body brightness light $l0, dark $l1, light again $l2"; fi
}
sandboxed

# unproven_on: the knob, in darkmode's domain; apps read it at launch, so the command says when
unp() { defaults read dev.mavergreen.darkmode TryUnproven 2>/dev/null; }
"$DM" light
out=$("$DM" unproven on 2>&1); st=$?
if [ $st = 0 ] && [ "$(unp)" = 1 ] && [ "$out" = "darkmode: unproven apps get darkmode at their next launch" ] &&
   [ "$("$DM" unproven status)" = on ] && [ "$("$DM" status)" = "light (unproven on)" ]; then ok unproven_on
else bad unproven_on "exit $st, said '$out', key '$(unp)', status '$("$DM" status)'"; fi

# unproven_off
out=$("$DM" unproven off 2>&1); st=$?
if [ $st = 0 ] && [ "$(unp)" = 0 ] && [ "$out" = "darkmode: unproven apps go back to their records at their next launch" ] &&
   [ "$("$DM" unproven status)" = off ] && [ "$("$DM" status)" = light ]; then ok unproven_off
else bad unproven_off "exit $st, said '$out', key '$(unp)', status '$("$DM" status)'"; fi

# unproven_bogus_is_usage
msg=$("$DM" unproven bogus 2>&1 >/dev/null); st=$?
m2=$("$DM" unproven 2>&1 >/dev/null); st2=$?
[ $st = 2 ] && [ $st2 = 2 ] && [ "$msg" = "usage: darkmode dark|light|auto|toggle|status|unproven on|off|status" ] && [ "$m2" = "$msg" ] &&
    [ "$(unp)" = 0 ] && ok unproven_bogus_is_usage || bad unproven_bogus_is_usage "exit $st/$st2, stderr '$msg' / '$m2'"

# unproven_root_refused
if have_sudo; then
    before=$(sudo -n defaults read dev.mavergreen.darkmode TryUnproven 2>/dev/null)
    msg=$(sudo -n "$DM" unproven on 2>&1 >/dev/null); st=$?
    after=$(sudo -n defaults read dev.mavergreen.darkmode TryUnproven 2>/dev/null)
    if [ $st = 2 ] && [ "$msg" = "darkmode: run as the user whose mode to change (sudo -u USER darkmode ...)" ] && [ "$before" = "$after" ]; then
        ok unproven_root_refused
    else bad unproven_root_refused "exit $st, message '$msg', root's key '$before' -> '$after'"; fi
else skip unproven_root_refused "needs sudo"; fi

# root_refused
if have_sudo; then
    before=$(sudo -n defaults read -g AppleInterfaceStyle 2>/dev/null)
    msg=$(sudo -n "$DM" dark 2>&1 >/dev/null); st=$?
    after=$(sudo -n defaults read -g AppleInterfaceStyle 2>/dev/null)
    if [ $st = 2 ] && [ "$msg" = "darkmode: run as the user whose mode to change (sudo -u USER darkmode ...)" ] && [ "$before" = "$after" ] && [ -z "$after" ]; then
        ok root_refused
    else bad root_refused "exit $st, message '$msg', root's key '$after'"; fi
else skip root_refused "needs sudo"; fi

# root_status_says_whose: `sudo darkmode status` prints root's own mode, and says so on stderr
if have_sudo; then
    out=$(sudo -n "$DM" status 2>"$T/err"); st=$?
    if [ $st = 0 ] && [ "$out" = light ] &&
       [ "$(cat "$T/err")" = "darkmode: this is root's own mode; for a user's: sudo -u USER darkmode status" ]; then
        ok root_status_says_whose
    else bad root_status_says_whose "exit $st, stdout '$out', stderr '$(cat "$T/err")'"; fi
else skip root_status_says_whose "needs sudo"; fi

# other_user_untouched
if ! have_sudo; then skip other_user_untouched "needs sudo"
elif dscl . -read /Users/dmtest >/dev/null 2>&1 || [ -e /Users/dmtest ]; then
    skip other_user_untouched "a user or home named dmtest already exists; not touching it"
else
    uid=600; used=$(dscl . -list /Users UniqueID | awk '{print $2}')
    while echo "$used" | grep -qx "$uid"; do uid=$((uid+1)); done
    "$DM" light
    sudo -n dscl . -create /Users/dmtest && dmtest_made=1
    sudo -n dscl . -create /Users/dmtest UserShell /bin/sh
    sudo -n dscl . -create /Users/dmtest UniqueID "$uid"
    sudo -n dscl . -create /Users/dmtest PrimaryGroupID 20
    sudo -n dscl . -create /Users/dmtest NFSHomeDirectory /Users/dmtest
    # the new record is looked up through the directory service's cache: wait until it resolves
    n=0; while [ $n -lt 50 ] && ! id dmtest >/dev/null 2>&1; do sleep 0.2; n=$((n+1)); done
    sudo -n mkdir -p /Users/dmtest/Library/Preferences && sudo -n chown -R dmtest:staff /Users/dmtest
    sudo -n -u dmtest "$DM" dark; st=$?
    # its own setting, read where it was written: wait until it says dark (up to 5 s)
    n=0; theirs=
    while [ $n -lt 25 ]; do
        theirs=$(sudo -n -u dmtest "$DM" status)
        [ "$theirs" = dark ] && break
        n=$((n+1)); sleep 0.2
    done
    mine=$("$DM" status)
    if [ $st = 0 ] && [ "$theirs" = dark ] && [ "$mine" = light ] && [ -z "$(style)" ]; then ok other_user_untouched
    else bad other_user_untouched "dmtest's exit $st and status '$theirs'; this user's status '$mine'"; fi
fi

if [ $fail = 0 ]; then echo "TOGGLE OK"; else echo "TOGGLE FAIL"; exit 1; fi
