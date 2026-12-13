#!/bin/sh
# platform: host-agnostic -- gh and sed; CI's Linux runner (pins-bot.yml) and any developer's shell
#   usage: pin-mip.sh fill
#          pin-mip.sh apply "TAG SHA256"
#          components/mip/version pins MIP as the Mavericks Forever mirror keeps it: TAG, a
#          mip-<version>-<sha12> release of Mavergreen/mavericksforever-mirror (Renovate moves it);
#          SHA256, its MIP.dmg's digest; MIN, the oldest com.Wowfunhappy.MavMIP the package accepts,
#          set by hand to what darkmode needs, so a newer MIP does not lock out an older one. fill
#          prints "TAG SHA256" when SHA256 does not match TAG (Renovate moved it), else nothing; SHA256
#          is the digest GitHub records for the release's MIP.dmg, and must begin with the tag's sha12.
#          A MIN above TAG's version fails: CI installs TAG's MIP. apply writes TAG and SHA256.
set -eu
F=components/mip/version
MIRROR=Mavergreen/mavericksforever-mirror
field() { sed -n "s/^$1=//p" "$F"; }
case "${1:-}" in
  fill)
    [ $# -eq 1 ] || { sed -n '3,4p' "$0" >&2; exit 2; }
    tag="$(field TAG)"
    ver="$(printf '%s\n' "$tag" | sed -n 's/^mip-\([0-9][0-9.]*\)-[0-9a-f]\{12\}$/\1/p')"
    [ -n "$ver" ] || { echo "pin-mip: TAG '$tag' is not mip-<version>-<sha12>" >&2; exit 1; }
    min="$(field MIN)"
    printf '%s\n' "$min" | grep -qx '[0-9][0-9.]*' || { echo "pin-mip: MIN '$min' is not a version" >&2; exit 1; }
    # field by field, as the preinstall compares a receipt with MIN
    if awk -v a="$min" -v b="$ver" 'BEGIN { n = split(a, x, "."); m = split(b, y, ".");
         for (i = 1; i <= (n > m ? n : m); i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 } exit 1 }'; then
      echo "pin-mip: MIN $min is above the pinned MIP's $ver, which CI installs" >&2; exit 1
    fi
    [ "$(field SHA256 | cut -c1-12)" != "${tag##*-}" ] || exit 0
    digest="$(gh api "repos/$MIRROR/releases/tags/$tag" --jq '.assets[] | select(.name == "MIP.dmg") | .digest')"
    sum="${digest#sha256:}"
    printf '%s\n' "$sum" | grep -qx '[0-9a-f]\{64\}' || { echo "pin-mip: $tag has no MIP.dmg with a sha256 digest" >&2; exit 1; }
    [ "$(printf '%s' "$sum" | cut -c1-12)" = "${tag##*-}" ] ||
      { echo "pin-mip: MIP.dmg's digest $sum does not begin with the tag's ${tag##*-}" >&2; exit 1; }
    echo "$tag $sum"
    ;;
  apply)
    [ $# -eq 2 ] || { sed -n '3,4p' "$0" >&2; exit 2; }
    min="$(field MIN)"
    set -- $2
    [ $# -eq 2 ] || { sed -n '3,4p' "$0" >&2; exit 2; }
    printf 'TAG=%s\nSHA256=%s\nMIN=%s\n' "$1" "$2" "$min" > "$F"
    ;;
  *) sed -n '3,4p' "$0" >&2; exit 2 ;;
esac
