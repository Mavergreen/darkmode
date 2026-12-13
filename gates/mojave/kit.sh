#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# gates/mojave/kit.sh <kit-dir> <Wave.jpg> — make <kit-dir>/darkmode-mojave-kit.tar.gz:
# what a Mojave Mac needs to measure native Dark Mode for darkmode, and
# nothing else (no payload, no git, no network beyond Apple's own updates).
#   darkmode-mojave-kit/prepare.command   the person's part (gates/mojave/prepare.sh)
#   darkmode-mojave-kit/run.command       the unattended part (gates/mojave/run.sh)
#   darkmode-mojave-kit/PROMPT.md, README.md   from <kit-dir>
#   darkmode-mojave-kit/darkmode/...      the sources those run
# Wave.jpg is 10.9's desktop picture, Preview's corpus photo (10.14 has none).
set -eu
[ $# -eq 2 ] || { echo "usage: $0 <kit-dir> <Wave.jpg>" >&2; exit 2; }
KD=$(cd "$1" && pwd); WAVE=$2
H=$(cd "$(dirname "$0")/.." && pwd); D=$(cd "$H/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/dmkit.XXXXXX"); trap 'rm -rf "$T"' EXIT
R=$T/darkmode-mojave-kit
mkdir -p "$R/darkmode/gates/vm" "$R/darkmode/gates/mojave" "$R/darkmode/gates/reference" "$R/darkmode/reference/dump" "$R/darkmode/reference/catalogues"
cd "$H"
cp gate.h gate.m catalogue.h catalogue.m harness.m pinned.m host_main.m reference.sh analyze.m native.sh corpus.sh README.md "$R/darkmode/gates/"
cp -R corpus "$R/darkmode/gates/"
# the pinned entries' artwork, where a maintainer recorded it (gates/harness.m skips them without)
[ ! -d widgets ] || cp -R widgets "$R/darkmode/gates/"
rm -f "$R/darkmode/gates/corpus/baseline.txt"
cp "$WAVE" "$R/darkmode/gates/corpus/Wave.jpg"
cp vm/run-app.sh vm/steps.sh vm/winlist.m vm/native-dm.sh "$R/darkmode/gates/vm/"
cp mojave/prepare.sh mojave/run.sh mojave/bar.sh "$R/darkmode/gates/mojave/"
cp "$D"/reference/dump/capture.sh "$D"/reference/dump/refdump.m "$D"/reference/dump/README.md "$R/darkmode/reference/dump/"
printf '#!/bin/sh\nexec sh "$(dirname "$0")/darkmode/gates/mojave/prepare.sh" "$@"\n' > "$R/prepare.command"
printf '#!/bin/sh\nexec sh "$(dirname "$0")/darkmode/gates/mojave/run.sh" "$@"\n' > "$R/run.command"
chmod +x "$R"/*.command
cp "$KD/PROMPT.md" "$KD/README.md" "$R/"
git -C "$D" rev-parse --short HEAD > "$R/darkmode/SOURCE" 2>/dev/null || echo unknown > "$R/darkmode/SOURCE"
git -C "$D" status --porcelain -- . | grep -q . && echo "(with uncommitted changes)" >> "$R/darkmode/SOURCE"
find "$R" -name '._*' -delete
# plain ustar: 10.14's tar refuses the pax attributes newer macOS adds
(cd "$T" && COPYFILE_DISABLE=1 tar --format ustar --no-xattrs --no-acls --no-mac-metadata -czf "$KD/darkmode-mojave-kit.tar.gz" darkmode-mojave-kit) || exit 1
shasum -a 256 "$KD/darkmode-mojave-kit.tar.gz" | sed "s#$KD/##" > "$KD/darkmode-mojave-kit.tar.gz.sha256"
echo "kit: $KD/darkmode-mojave-kit.tar.gz ($(du -h "$KD/darkmode-mojave-kit.tar.gz" | cut -f1))"
