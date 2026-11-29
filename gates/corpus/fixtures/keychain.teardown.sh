#!/bin/sh
# deletes only dmgate-Keychain (and so dmgate-item). The user's keychain
# search list is rewritten only when dmgate-Keychain is on it, without it,
# paths kept whole; never when it can't be read or would end up empty.
K=$HOME/Library/Keychains/dmgate-Keychain.keychain
out=$(security list-keychains -d user) && [ -n "$out" ] || exit 0
case $out in
    *dmgate-Keychain*)
        set --
        nl='
'
        old=$IFS; IFS=$nl
        for l in $out; do
            p=$(printf '%s\n' "$l" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')
            case $p in *dmgate-Keychain*|"") ;; *) set -- "$@" "$p" ;; esac
        done
        IFS=$old
        [ $# -gt 0 ] && security list-keychains -d user -s "$@" ;;
esac
[ -f "$K" ] && security delete-keychain "$K"
exit 0
