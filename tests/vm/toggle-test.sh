#!/bin/sh
# platform: macOS-only -- 10.9 VM, Aqua session
# tests/vm/toggle-test.sh <build-dir> — the one switch, per user: `darkmode` sets and reads
# Apple's keys in the running user's global preferences, tells everyone, and the payload follows.
# Needs the built darkmode, notelisten, winlum, it_switch and DarkMode.bundle in
# <build-dir>, and passwordless sudo for the cases that make a user or install the bundle (those say
# SKIP without it). Leaves the user's mode, MIP's state and the installed bundle as it found them.
B=${1:-.}
DM=$B/darkmode NL=$B/notelisten WL=$B/winlum
fail=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL - $1${2:+ ($2)}"; fail=1; }
skip() { echo "SKIP - $1 ($2)"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/toggle-test.XXXXXX") || exit 1
saved_style=$(defaults read -g AppleInterfaceStyle 2>/dev/null)
saved_auto=$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)
MIP=/usr/share/mip BUNDLE=$MIP/Bundles/DarkMode.bundle
mip_touched=0 dmtest_made=0
cleanup() {
    pkill -x TextEdit 2>/dev/null
    if [ $mip_touched = 1 ]; then
        sudo -n rm -rf "$BUNDLE" 2>/dev/null
        [ ! -d "$T/orig.bundle" ] || sudo -n cp -R "$T/orig.bundle" "$BUNDLE"
        sudo -n touch $MIP/disabled
    fi
    if [ $dmtest_made = 1 ]; then
        sudo -n dscl . -delete /Users/dmtest 2>/dev/null
        sudo -n rm -rf /Users/dmtest
    fi
    if [ -n "$saved_style" ]; then defaults write -g AppleInterfaceStyle "$saved_style"; else defaults delete -g AppleInterfaceStyle 2>/dev/null; fi
    if [ -n "$saved_auto" ]; then defaults write -g AppleInterfaceStyleSwitchesAutomatically -bool "$([ "$saved_auto" = 1 ] && echo true || echo false)"; else defaults delete -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null; fi
    sudo -n rm -rf "$T" 2>/dev/null; rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
style() { defaults read -g AppleInterfaceStyle 2>/dev/null; }
auto() { defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null; }
have_sudo() { sudo -n true 2>/dev/null; }

"$DM" light
[ -z "$(style)" ] && ok "start light" || bad "start light"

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
"$NL" dev.mavergreen.darkmode.changed AppleInterfaceThemeChangedNotification 2 > "$T/notes" &
lp=$!
n=0; while ! grep -q ready "$T/notes" 2>/dev/null && [ $n -lt 20 ]; do sleep 0.1; n=$((n+1)); done
"$DM" dark
wait $lp
if grep -qx 'darwin dev.mavergreen.darkmode.changed' "$T/notes" && grep -qx 'distributed AppleInterfaceThemeChangedNotification' "$T/notes"; then
    ok both_notifications
else bad both_notifications "heard: $(tr '\n' ';' < "$T/notes")"; fi

# payload_follows: it_switch, the setting its only input
"$DM" light
if out=$(cd "$B" && sh gates/suite.sh ./it_switch 2>&1); then ok payload_follows; else bad payload_follows "$out"; fi

# sandboxed_follows: TextEdit with the payload, MIP on
# settle <dark|light>: TextEdit's body brightness, sampled each half second for up to 3 s until it is that dark/light
settle() {
    n=0
    while :; do
        v=$("$WL" TextEdit)
        awk -v v="${v:-0.5}" -v w="$1" 'BEGIN{exit !((w == "dark" && v < 0.4) || (w == "light" && v > 0.6))}' && break
        n=$((n+1)); [ $n -lt 6 ] || break
        sleep 0.5
    done
    echo "$v"
}
sandboxed() {
    if ! have_sudo || [ ! -f $MIP/loader.dylib ] || [ ! -d "$B/DarkMode.bundle" ]; then
        skip sandboxed_follows "needs sudo, MIP and a built DarkMode.bundle"; return
    fi
    "$DM" light
    sudo -n cp -R "$BUNDLE" "$T/orig.bundle" || { bad sandboxed_follows "cannot save the installed bundle"; return; }
    mip_touched=1
    sudo -n rm -rf "$BUNDLE"; sudo -n cp -R "$B/DarkMode.bundle" "$BUNDLE"
    sudo -n rm -f $MIP/disabled
    echo hello > "$T/doc.txt"
    open -a TextEdit "$T/doc.txt"
    n=0; while [ $n -lt 20 ] && ! "$WL" TextEdit >/dev/null 2>&1; do sleep 0.5; n=$((n+1)); done
    sleep 1
    l0=$("$WL" TextEdit)
    "$DM" dark; l1=$(settle dark)
    "$DM" light; l2=$(settle light)
    pkill -x TextEdit; sleep 1
    sudo -n touch $MIP/disabled
    sudo -n rm -rf "$BUNDLE"; sudo -n cp -R "$T/orig.bundle" "$BUNDLE"; mip_touched=0
    if awk -v a="${l0:-0}" -v b="${l1:-1}" -v c="${l2:-0}" 'BEGIN{exit !(a > 0.6 && b < 0.4 && c > 0.6)}'; then ok sandboxed_follows
    else bad sandboxed_follows "TextEdit body brightness light $l0, dark $l1, light again $l2"; fi
}
sandboxed

# root_refused
if have_sudo; then
    before=$(sudo -n defaults read -g AppleInterfaceStyle 2>/dev/null)
    msg=$(sudo -n "$DM" dark 2>&1 >/dev/null); st=$?
    after=$(sudo -n defaults read -g AppleInterfaceStyle 2>/dev/null)
    if [ $st = 2 ] && [ "$msg" = "darkmode: run as the user whose mode to change (sudo -u USER darkmode ...)" ] && [ "$before" = "$after" ] && [ -z "$after" ]; then
        ok root_refused
    else bad root_refused "exit $st, message '$msg', root's key '$after'"; fi
else skip root_refused "needs sudo"; fi

# other_user_untouched
if have_sudo; then
    "$DM" light
    sudo -n dscl . -create /Users/dmtest && dmtest_made=1
    sudo -n dscl . -create /Users/dmtest UserShell /bin/sh
    sudo -n dscl . -create /Users/dmtest UniqueID 598
    sudo -n dscl . -create /Users/dmtest PrimaryGroupID 20
    sudo -n dscl . -create /Users/dmtest NFSHomeDirectory /Users/dmtest
    sudo -n mkdir -p /Users/dmtest && sudo -n chown dmtest:staff /Users/dmtest
    sudo -n -u dmtest "$DM" dark; st=$?
    theirs=$(sudo -n -u dmtest "$DM" status)
    mine=$("$DM" status)
    if [ $st = 0 ] && [ "$theirs" = dark ] && [ "$mine" = light ] && [ -z "$(style)" ]; then ok other_user_untouched
    else bad other_user_untouched "dmtest's exit $st and key '$theirs'; this user's status '$mine'"; fi
else skip other_user_untouched "needs sudo"; fi

if [ $fail = 0 ]; then echo "TOGGLE OK"; else echo "TOGGLE FAIL"; exit 1; fi
