#!/bin/sh
# platform: host-agnostic
# tests/pin-mip-test.sh — scripts/pin-mip.sh against a stub gh and a scratch repo.
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/pin-mip.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok - $1"; }
bad() { echo "not ok - $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/    /'; fail=1; }
SUM=abcdef012345aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
mkdir -p "$T/bin"
# the stub answers the one call pin-mip.sh makes: the MIP.dmg asset's digest
cat > "$T/bin/gh" <<STUB
#!/bin/sh
case "\$*" in
  *releases/tags/mip-2026.12.08-abcdef012345*) echo "sha256:$SUM" ;;
  *releases/tags/mip-2026.12.09-000000000000*) echo "sha256:$SUM" ;;
  *) echo "HTTP 404" >&2; exit 1 ;;
esac
STUB
chmod +x "$T/bin/gh"
r=$T/repo; mkdir -p "$r/components/mip"; cd "$r" || exit 1
# Renovate's bump: TAG moved, SHA256 and MIN still the old pin's
printf 'TAG=mip-2026.12.08-abcdef012345\nSHA256=%064d\nMIN=2026.11.27\n' 0 > components/mip/version
pin() { PATH="$T/bin:$PATH" sh "$REPO/scripts/pin-mip.sh" "$@"; }

out=$(pin fill 2>&1); st=$?
[ $st = 0 ] && [ "$out" = "mip-2026.12.08-abcdef012345 $SUM" ] && ok "fill: a moved tag gets its digest, not a new floor" || bad "fill: a moved tag" "$st $out"
pin apply "$out" && grep -qx "SHA256=$SUM" components/mip/version && grep -qx 'MIN=2026.11.27' components/mip/version \
  && grep -qx 'TAG=mip-2026.12.08-abcdef012345' components/mip/version && ok "apply: writes SHA256 and keeps MIN" || bad "apply" "$(cat components/mip/version)"
out=$(pin fill 2>&1); st=$?
[ $st = 0 ] && [ -z "$out" ] && ok "fill: a filled pin prints nothing" || bad "fill: filled" "$st $out"
printf 'TAG=mip-2026.12.08-abcdef012345\nSHA256=%s\nMIN=2026.12.10\n' "$SUM" > components/mip/version
out=$(pin fill 2>&1); st=$?
[ $st != 0 ] && printf '%s' "$out" | grep -q 'MIN 2026.12.10 is above' && ok "fill: a floor above the pinned MIP is refused" || bad "fill: floor above" "$st $out"
printf 'TAG=mip-2026.12.08-abcdef012345\nSHA256=%s\nMIN=2026.9.30\n' "$SUM" > components/mip/version
out=$(pin fill 2>&1); st=$?
[ $st = 0 ] && [ -z "$out" ] && ok "fill: a floor compares by field, 9 below 12" || bad "fill: field compare" "$st $out"
printf 'TAG=mip-2026.12.09-000000000000\nSHA256=%s\nMIN=2026.11.27\n' "$SUM" > components/mip/version
out=$(pin fill 2>&1); st=$?
[ $st != 0 ] && printf '%s' "$out" | grep -q 'does not begin with the tag' && ok "fill: a digest the tag does not name is refused" || bad "fill: mismatch" "$st $out"
printf 'TAG=mip-2027.01.01-abcdef012345\nMIN=2026.11.27\n' > components/mip/version
out=$(pin fill 2>&1); st=$?
[ $st != 0 ] && ok "fill: a tag the mirror lacks fails" || bad "fill: missing tag" "$st $out"

if [ $fail = 0 ]; then echo "PIN-MIP OK"; else echo "PIN-MIP FAIL"; exit 1; fi
