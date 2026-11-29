#!/bin/sh
# a keychain of our own, dmgate-Keychain (password dmgate), holding a
# generic password dmgate-item, added to the user's search list so Keychain
# Access shows it. Our own keychain: the login keychain is locked to ssh.
# The search list is read whole (paths with spaces kept) and only appended to.
set -e
K=$HOME/Library/Keychains/dmgate-Keychain.keychain
[ -f "$K" ] || security create-keychain -p dmgate "$K"
security unlock-keychain -p dmgate "$K"
security add-generic-password -a dmgate -s dmgate-item -l dmgate-item -w dmgate -U "$K"
out=$(security list-keychains -d user)
[ -n "$out" ] || { echo "keychain: cannot read the search list" >&2; exit 1; }
case $out in *dmgate-Keychain*) exit 0 ;; esac
set --
nl='
'
old=$IFS; IFS=$nl
for l in $out; do
    p=$(printf '%s\n' "$l" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')
    [ -n "$p" ] && set -- "$@" "$p"
done
IFS=$old
security list-keychains -d user -s "$@" "$K"
