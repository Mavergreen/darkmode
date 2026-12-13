#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# gates/vm/steps.sh plan <corpus-file> — a corpus file as a plan, one line
# per step, with keys and menus turned into the AppleScript that will be sent
# (POSIX sh + awk: runs on the host for --dry-run and on the VM):
#   APP <bundle-id>   FIXTURE <name>   STATE <name>
#   OPEN <path>   OSA <applescript>   SH <shell line>   WAIT <seconds>
# Corpus lines (indentation and # comments ignored):
#   app <bundle-id> | fixture <name> | state <name>
#   open <path> | key <mods>+<key> | menu <Menu> > <Item> [> <Item>...]
#   osa <applescript> | sh <shell line> | wait <seconds>
# A bad line fails with <file>:<line>: <why>.
set -u
[ "${1:-}" = plan ] && [ $# -eq 2 ] || { echo "usage: $0 plan <corpus-file>" >&2; exit 2; }
f=$2
[ -r "$f" ] || { echo "$f: cannot read" >&2; exit 1; }
awk -v F="$(basename "$f")" '
function die(why) { printf "%s:%d: %s\n", F, NR, why > "/dev/stderr"; err = 1; exit 1 }
function rest(   s) { s = $0; sub(/^[ \t]*[^ \t]+[ \t]*/, "", s); sub(/[ \t]+$/, "", s); return s }
function q(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return "\"" s "\"" }
function keystep(spec,   n, p, i, m, mods, k, code) {
    n = split(spec, p, "+"); k = p[n]; mods = ""
    for (i = 1; i < n; i++) {
        m = p[i]
        if (m == "cmd" || m == "command") m = "command down"
        else if (m == "shift") m = "shift down"
        else if (m == "opt" || m == "option" || m == "alt") m = "option down"
        else if (m == "ctrl" || m == "control") m = "control down"
        else die("unknown modifier \x27" p[i] "\x27")
        mods = mods (mods == "" ? "" : ", ") m
    }
    code = (k == "return") ? 36 : (k == "enter") ? 76 : (k == "escape" || k == "esc") ? 53 : (k == "tab") ? 48 : \
           (k == "delete") ? 51 : (k == "space") ? 49 : (k == "left") ? 123 : (k == "right") ? 124 : \
           (k == "down") ? 125 : (k == "up") ? 126 : ""
    if (code == "" && length(k) != 1) die("unknown key \x27" k "\x27")
    return "tell application \"System Events\" to " (code != "" ? "key code " code : "keystroke " q(k)) \
           (mods != "" ? " using {" mods "}" : "")
}
function menustep(spec,   n, p, i, s) {
    n = split(spec, p, / *> */)
    if (n < 2) die("menu wants <Menu> > <Item>")
    s = "click menu item " q(p[n])
    for (i = n - 1; i >= 2; i--) s = s " of menu " q(p[i]) " of menu item " q(p[i])
    s = s " of menu " q(p[1]) " of menu bar 1"
    return "tell application \"System Events\" to tell (first process whose bundle identifier is " q(bid) ") to " s
}
/^[ \t]*(#|$)/ { next }
{
    kind = $1; arg = rest()
    if (kind == "app") { if (NF != 2) die("app wants one bundle id"); bid = arg; print "APP " arg; next }
    if (kind == "fixture") { if (NF != 2) die("fixture wants one name"); print "FIXTURE " arg; next }
    if (kind == "state") { if (bid == "") die("state before app"); if (NF != 2) die("state wants one word"); print "STATE " arg; instate = 1; next }
    if (kind !~ /^(open|key|menu|osa|sh|wait)$/) die("unknown step \x27" kind "\x27")
    if (!instate) die("step before any state")
    if (arg == "") die(kind " wants an argument")
    if (kind == "open") print "OPEN " arg
    else if (kind == "key") print "OSA " keystep(arg)
    else if (kind == "menu") print "OSA " menustep(arg)
    else if (kind == "osa") print "OSA " arg
    else if (kind == "sh") print "SH " arg
    else if (kind == "wait") { if (arg !~ /^[0-9.]+$/) die("wait wants seconds"); print "WAIT " arg }
    else die("unknown step \x27" kind "\x27")
}
END { if (!err && bid == "") { printf "%s: no app line\n", F > "/dev/stderr"; exit 1 } }
' "$f"
