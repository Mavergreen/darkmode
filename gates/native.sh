#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# gates/native.sh <out-dir> [<app>...] — `corpus.sh --native`: the corpus
# under the system's own Dark Mode on this Mac (10.14+, no payload), for the
# driven bar (gates/README.md, "The apps reference"). Run in the logged-in
# user's session, from a process that has Accessibility and may script
# System Events and the corpus apps (a person grants those once; gates/mojave/).
# Each app runs as on the 10.9 VM (gates/vm/run-app.sh: launched light,
# switched, launched dark, switched), with gates/vm/native-dm.sh switching
# the mode. Then gates/analyze scores the captures, and
#   <out-dir>/scores.txt                    per window, as corpus.sh's
#   <out-dir>/apps-macos-<version>.txt      per app and state, the worst of
#                                           its windows: the apps reference
#   <out-dir>/settings.txt                  what the run ran under
#   <out-dir>/out/<app>/...                 the captures (run-app.sh's layout)
# Appearance is left at what this Mac has (the 10.9 VM runs its defaults:
# Blue, translucent menu bar) and recorded; the mode is put back afterwards.
# Env: WAVE (Preview's photo, 10.9's /Library/Desktop Pictures/Wave.jpg;
# default that path, else gates/corpus/Wave.jpg), PIM_APP (default
# ~/Library/Application Support/dmgate/dmgate-PIM.app: built once, then kept,
# so the Contacts and Calendar grants a person gave it hold), SETTLE, STEADY
# and LAUNCH (run-app.sh's).
set -u
G=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { echo "usage: $0 <out-dir> [<app>...]" >&2; exit 2; }
O=$1; shift
case $(uname -r) in 1[0-7].*) echo "native: needs 10.14 or later (system Dark Mode)" >&2; exit 2 ;; esac
apps=$*
[ -n "$apps" ] || apps=$(for f in "$G"/corpus/*.corpus; do basename "$f" .corpus; done)
mkdir -p "$O/bin" "$O/out" "$O/corpus" /tmp/dmgate
O=$(cd "$O" && pwd)
ver=$(sw_vers -productVersion)
export WINLIST="$O/bin/winlist"
export PIM_APP="${PIM_APP:-$HOME/Library/Application Support/dmgate/dmgate-PIM.app}"
mkdir -p "$(dirname "$PIM_APP")"
cc -O2 -framework Foundation -framework ApplicationServices -o "$WINLIST" "$G/vm/winlist.m" || exit 1
cc -O2 -fno-objc-arc -Wno-deprecated-declarations -framework Cocoa -o "$O/bin/analyze" "$G/analyze.m" || exit 1

was=$(osascript -e 'tell application "System Events" to tell appearance preferences to get dark mode') ||
    { echo "native: cannot script System Events (Automation, Accessibility: gates/mojave/)" >&2; exit 1; }
{
    echo "os $ver $(sw_vers -buildVersion)"
    echo "dark_mode_before $was"
    echo "accent $(defaults read -g AppleAccentColor 2>/dev/null || echo default)"
    echo "highlight $(defaults read -g AppleHighlightColor 2>/dev/null || echo default)"
    echo "reduce_transparency $(defaults read com.apple.universalaccess reduceTransparency 2>/dev/null || echo default)"
    echo "increase_contrast $(defaults read com.apple.universalaccess increaseContrast 2>/dev/null || echo default)"
    echo "locale $(defaults read -g AppleLocale 2>/dev/null)"
    system_profiler SPDisplaysDataType 2>/dev/null | sed -n 's/^ *Resolution: */resolution /p; s/^ *UI Looks like: */looks_like /p'
} > "$O/settings.txt"

# the corpus, Preview's photo pointed at a copy where 10.14 has none
wave=${WAVE:-/Library/Desktop Pictures/Wave.jpg}
[ -f "$wave" ] || wave=$G/corpus/Wave.jpg
cp -R "$G/corpus/fixtures" "$O/corpus/"
for a in $apps; do
    [ -f "$G/corpus/$a.corpus" ] || { echo "native: no corpus file for $a" >&2; exit 2; }
    sed "s#/Library/Desktop Pictures/Wave.jpg#$wave#" "$G/corpus/$a.corpus" > "$O/corpus/$a.corpus"
done
case " $apps " in *" preview "*) [ -f "$wave" ] || echo "native: no Wave.jpg ($wave): Preview's state will have no window" >&2 ;; esac

fixtures=
for a in $apps; do
    for f in $(sed -n 's/^fixture  *//p' "$O/corpus/$a.corpus"); do
        case " $fixtures " in *" $f "*) ;; *) fixtures="$fixtures $f" ;; esac
    done
done
finish() {
    for f in $fixtures; do sh "$O/corpus/fixtures/$f.teardown.sh" || echo "native: fixture $f: teardown failed" >&2; done
    sh "$G/vm/native-dm.sh" "$([ "$was" = true ] && echo dark || echo light)" >/dev/null
}
trap finish EXIT
trap 'exit 130' INT TERM
for f in $fixtures; do
    sh "$O/corpus/fixtures/$f.setup.sh" || { echo "native: fixture $f: setup failed" >&2; exit 1; }
done

# run-app.sh runs $DM itself and ignores its failures: one that cannot run
# would capture light where dark is meant, so prove it switches first
dm="$G/vm/native-dm.sh"
"$dm" dark >/dev/null && "$dm" light >/dev/null || { echo "native: $dm cannot switch the mode" >&2; exit 1; }
for a in $apps; do
    echo "native: $a"
    DM="$dm" ART_TMPDIR="$O/art" sh "$G/vm/run-app.sh" "$O/corpus/$a.corpus" "$O/out/$a" < /dev/null
done

"$O/bin/analyze" "$O/out" "$G/corpus/allow.txt" > "$O/scores.txt" || echo "native: analyze reported missing captures" >&2
{
    echo "# apps reference: native Dark Mode, macOS $ver ($(sw_vers -buildVersion)), gates/native.sh $(date -u +%Y-%m-%d)"
    echo "# per app and state, the worst of its windows' dark captures (gates/analyze);"
    echo "# margin, noise and ceiling as gates/README.md's example: the maintainer sets them"
    echo "margin 0.02"
    echo "noise 0.006"
    echo "ceiling light_area=0.05 low_contrast_text=0.10"
    awk '$3 != "-" {
            k = $1 " " $2; la = $4; lc = $5; sub(/.*=/, "", la); sub(/.*=/, "", lc)
            if (!(k in A) || la + 0 > A[k] + 0) A[k] = la
            if (!(k in L) || lc + 0 > L[k] + 0) L[k] = lc
         }
         END { for (k in A) printf "%s light_area=%s low_contrast_text=%s\n", k, A[k], L[k] }' "$O/scores.txt" | sort
} > "$O/apps-macos-$ver.txt"
awk '$NF == "crash=1" { print "native: " $1 " " $2 ": crashed" }' "$O/scores.txt" >&2
echo "native: wrote $O/apps-macos-$ver.txt ($(grep -c '^[a-z]* [a-z]* light_area=' "$O/apps-macos-$ver.txt") app states)"
