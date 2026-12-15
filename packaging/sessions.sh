# platform: macOS-only -- the running system's users' sessions, for the package's root hooks and install.sh
# The logged-in users' sessions, and a command run as one of them inside theirs. build-pkg.sh puts this
# after the first line of the postinstall hook and of pre-uninstall; install.sh sources it.
# The tools are the system's: PATH is the system's directories alone. DM_HOOK_BIN, set only by
# tests/package-hooks-test.sh, puts its stubs first.
# DM_HOOK_BIN is for tests only; whoever can set it for a root installer already has root.
PATH=${DM_HOOK_BIN:+$DM_HOOK_BIN:}/usr/bin:/bin:/usr/sbin:/sbin
_dm_label=dev.mavergreen.darkmode.helper
# the helper's whole command line, as pgrep -f and pkill -f match it (an extended regex): its own
# executable, run with no arguments by its agent, and nothing that merely mentions that path
_dm_helper_cmd='^/usr/local/mavergreen/darkmode/libexec/Dark Mode\.app/Contents/MacOS/Dark Mode$'
# Each logged-in user's session, "<loginwindow pid> <uid>"; the login window's own (root's) is no one's.
_dm_sessions() {
    ps -axo pid=,uid=,comm= 2>/dev/null | awk '$2 != 0 && ($3 == "loginwindow" || $3 ~ /\/loginwindow$/) { print $1, $2 }'
}
# platform: as the user, in their session: root's own launchctl talks to root's bootstrap, not the
#   user's Aqua one, and the switch writes only the user's own setting (it refuses root)
_dm_as() {   # _dm_as <loginwindow pid> <uid> <command>...
    _dm_g=$(id -g "$2") || return 1
    _dm_p=$1 _dm_u=$2; shift 2
    launchctl bsexec "$_dm_p" chroot -u "$_dm_u" -g "$_dm_g" / "$@" < /dev/null
}
# Dark Mode.app stopped in a session. A failed unload would leave a KeepAlive job respawning it, so
# a helper still running from the package's path has its job removed and is killed.
_dm_stop_helper() {   # _dm_stop_helper <loginwindow pid> <uid> <agent plist>
    _dm_as "$1" "$2" launchctl unload -S Aqua "$3" > /dev/null 2>&1
    if pgrep -u "$2" -f "$_dm_helper_cmd" > /dev/null 2>&1; then
        _dm_as "$1" "$2" launchctl remove "$_dm_label" > /dev/null 2>&1
        pkill -u "$2" -f "$_dm_helper_cmd" > /dev/null 2>&1
    fi
    return 0
}
