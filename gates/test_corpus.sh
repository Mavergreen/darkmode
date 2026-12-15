#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# gates/test_corpus.sh — host test for the corpus runner, no VM: step plans,
# window keys, the widget report, and how corpus.sh treats the VM (a stub
# ssh). Last line CORPUS OK/FAIL.
set -u
G=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/corpus.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; [ $# -gt 1 ] && echo "$2" | sed 's/^/    /'; fail=1; }
contains() { if echo "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1: no '$3'" "$2"; fi; }

# --- step plans
mkdir -p "$T/corpus/fixtures"
cat > "$T/corpus/textedit.corpus" <<'C'
# TextEdit: a new document
app com.apple.TextEdit
fixture docs
state new
  key cmd+n
  wait 2
state save
  key cmd+shift+s
  menu Format > Font > Show Fonts
  key return
C
out=$(CORPUS_DIR="$T/corpus" sh "$G/corpus.sh" --dry-run textedit 2>&1); st=$?
[ $st -eq 0 ] && ok "dry run exits 0" || bad "dry run exit $st" "$out"
contains "key becomes a keystroke" "$out" 'OSA tell application "System Events" to keystroke "n" using {command down}'
contains "modifiers combine" "$out" 'keystroke "s" using {command down, shift down}'
contains "named key becomes a key code" "$out" 'OSA tell application "System Events" to key code 36'
contains "menu path becomes a click" "$out" 'click menu item "Show Fonts" of menu "Font" of menu item "Font" of menu "Format" of menu bar 1'
contains "wait kept" "$out" 'WAIT 2'
contains "states listed" "$out" 'STATE save'
printf 'app com.apple.TextEdit\nstate a\n  key cmd+n\n  frobnicate x\n' > "$T/corpus/broken.corpus"
out=$(CORPUS_DIR="$T/corpus" sh "$G/corpus.sh" --dry-run broken 2>&1); st=$?
[ $st -ne 0 ] && ok "unknown step fails" || bad "unknown step exit 0" "$out"
contains "unknown step names its line" "$out" 'broken.corpus:4: unknown step'
rm "$T/corpus/broken.corpus"

# --- --generic: an app with no corpus file, driven by generic.corpus.in
out=$(sh "$G/corpus.sh" --dry-run --generic com.apple.TextEdit 2>&1); st=$?
[ $st -eq 0 ] && ok "generic dry run exits 0" || bad "generic dry run exit $st" "$out"
contains "generic: named for its bundle id" "$out" '== generic-com.apple.TextEdit'
contains "generic: the app" "$out" 'APP com.apple.TextEdit'
for s in launch new prefs open-panel; do contains "generic: state $s" "$out" "STATE $s"; done
contains "generic: cmd+n" "$out" 'keystroke "n" using {command down}'
contains "generic: cmd+," "$out" 'keystroke "," using {command down}'
contains "generic: cmd+o" "$out" 'keystroke "o" using {command down}'
contains "generic: escape" "$out" 'key code 53'
out=$(sh "$G/corpus.sh" --dry-run --generic 2>&1); st=$?
[ $st -eq 2 ] && ok "generic wants a bundle id" || bad "generic with no bundle id: exit $st" "$out"
# a window with a capture missing is not a failure for generic-* (not every
# app has every window), and still is for a corpus app
for a in generic-com.example.x textedit; do
    mkdir -p "$T/gm-$a/$a/prefs"; printf 'Prefs\t1 1 10 10\n' > "$T/gm-$a/$a/prefs/windows.txt"
done
: > "$T/gm-baseline.txt"
out=$(BASELINE="$T/gm-baseline.txt" sh "$G/corpus.sh" --report "$T/gm-generic-com.example.x" generic-com.example.x 2>&1); st=$?
[ $st -eq 0 ] && ok "generic: a missing capture is not a failure" || bad "generic missing capture: exit $st" "$out"
contains "generic: ... but is reported" "$out" "missing capture"
out=$(BASELINE="$T/gm-baseline.txt" sh "$G/corpus.sh" --report "$T/gm-textedit" textedit 2>&1); st=$?
[ $st -ne 0 ] && ok "a corpus app's missing capture still fails" || bad "corpus app missing capture: exit 0" "$out"

# --- window keys: unique and stable (Review Focus 4)
/usr/bin/clang -fno-objc-arc -framework Foundation -framework ApplicationServices -o "$T/winlist" "$G/vm/winlist.m" 2>"$T/cc.log" || bad "winlist builds" "$(cat "$T/cc.log")"
keys=$(printf 'Untitled\nUntitled\n\n\nInbox (3)\nUntitled\na/b\n' | "$T/winlist" --keys | tr '\n' ' ')
[ "$keys" = "Untitled Untitled#2 win1 win2 Inbox Untitled#3 a_b " ] && ok "window keys unique and stable" || bad "window keys: '$keys'"
# a count the window shows in its title changes from run to run: not part of the key
keys=$(printf 'All Contacts (5 cards)\nDictionary (More than 1,000 found)\nActivity Monitor (My Processes)\n(3)\n' | "$T/winlist" --keys | tr '\n' ' ')
[ "$keys" = "All_Contacts Dictionary Activity_Monitor_(My_Processes) (3) " ] && ok "window keys leave out a title's count" || bad "window keys with counts: '$keys'"
keys=$(printf 'win1\n\nUntitled\nUntitled\nUntitled#2\n' | "$T/winlist" --keys | tr '\n' ' ')
[ "$keys" = "win1 win1#2 Untitled Untitled#2 Untitled#2#2 " ] && ok "titles never collide with made keys" || bad "colliding keys: '$keys'"

# --- widget report: classes the catalogue lacks
R="$T/results"; mkdir -p "$R/textedit/widgets"
: > "$R/textedit/widgets/kCUIWidgetFoo-normal.png"; : > "$R/textedit/widgets/kCUIWidgetFoo-inactive.png"
: > "$R/textedit/widgets/pushbutton-normal.png"
: > "$T/empty-baseline.txt"
out=$(BASELINE="$T/empty-baseline.txt" sh "$G/corpus.sh" --report "$R" 2>&1)
contains "unknown widget reported" "$out" "WIDGET kCUIWidgetFoo"
[ "$(echo "$out" | grep -c 'WIDGET kCUIWidgetFoo')" = 1 ] && ok "reported once" || bad "reported more than once" "$out"
echo "$out" | grep -q "WIDGET pushbutton" && bad "catalogued widget reported" "$out" || ok "catalogued widget not reported"

printf 'textedit new Untitled light_area=0.1000 low_contrast_text=0.0000 restore=0.0000 crash=0\n' > "$T/te-baseline.txt"
R2="$T/results2"; mkdir -p "$R2"
out=$(BASELINE="$T/te-baseline.txt" sh "$G/corpus.sh" --report "$R2" textedit 2>&1); st=$?
[ $st -ne 0 ] && echo "$out" | grep -q "MISSING textedit new Untitled" && ok "an app asked for with no results is missing" || bad "app with no results: exit $st" "$out"

rm -f "$T/nobase.txt"
BASELINE="$T/nobase.txt" sh "$G/corpus.sh" --report "$R2" textedit >/dev/null 2>&1
[ -e "$T/nobase.txt" ] && bad "check mode created a baseline file" || ok "check mode creates no baseline file"

# --- accept-worse for one app still reports another app that got worse
R3="$T/results3"
for a in one two; do
    d="$R3/$a/s"; mkdir -p "$d"; printf 'w\t0 0 100 100\n' > "$d/windows.txt"; : > "$d/crash.txt"
    "$G/analyze" --synth dark "$d/w.light0.png"; "$G/analyze" --synth dark "$d/w.light1.png"; "$G/analyze" --synth half "$d/w.dark.png"
done
{ echo "one s w light_area=0.0000 low_contrast_text=0.0000 restore=0.0000 crash=0"
  echo "two s w light_area=0.0000 low_contrast_text=0.0000 restore=0.0000 crash=0"; } > "$T/aw-baseline.txt"
out=$(BASELINE="$T/aw-baseline.txt" sh "$G/corpus.sh" --accept-worse one "on purpose" --report "$R3" one two 2>&1); st=$?
echo "$out" | grep -q "WORSE two s w light_area" && [ $st -ne 0 ] && ok "accept-worse reports another app worse" || bad "accept-worse hid two (exit $st)" "$out"
grep -q "^one s w light_area=0.5000" "$T/aw-baseline.txt" && ok "accept-worse raised its app" || bad "accept-worse did not raise one" "$(cat "$T/aw-baseline.txt")"

# --- accept names its apps: a report holding others leaves their rows alone
{ echo "one s w light_area=0.9000 low_contrast_text=0.9000 restore=0.9000 crash=0"
  echo "two s w light_area=0.9000 low_contrast_text=0.9000 restore=0.9000 crash=0"; } > "$T/an-baseline.txt"
out=$(BASELINE="$T/an-baseline.txt" sh "$G/corpus.sh" --accept --report "$R3" one 2>&1)
[ "$(grep -c '^two ' "$T/an-baseline.txt")" = 1 ] && grep -q "^two s w light_area=0.9000" "$T/an-baseline.txt" \
    && ok "accept leaves an app it was not asked for alone" || bad "accept touched two" "$(cat "$T/an-baseline.txt")"
grep -q "^one s w light_area=0.5000" "$T/an-baseline.txt" && ok "accept takes its app's run" || bad "accept did not take one" "$(cat "$T/an-baseline.txt")"
echo "$out" | grep -q "two" && bad "accept reported an app it was not asked for" "$out" || ok "accept reports only its apps"
{ echo "one s w light_area=0.0000 low_contrast_text=0.0000 restore=0.0000 crash=0"
  echo "two s w light_area=0.9000 low_contrast_text=0.9000 restore=0.9000 crash=0"; } > "$T/aw2-baseline.txt"
BASELINE="$T/aw2-baseline.txt" sh "$G/corpus.sh" --accept-worse one "on purpose" --report "$R3" one >/dev/null 2>&1
[ "$(grep -c '^two ' "$T/aw2-baseline.txt")" = 1 ] && ok "accept-worse leaves an app it was not asked for alone" || bad "accept-worse touched two" "$(cat "$T/aw2-baseline.txt")"

# --- run-app: a shell step cannot swallow the steps after it (stub macOS tools)
mkdir -p "$T/ra"
for c in open osascript screencapture pkill killall; do printf '#!/bin/sh\nexit 0\n' > "$T/ra/$c"; done
printf '#!/bin/sh\nexit 1\n' > "$T/ra/pgrep"
printf '#!/bin/sh\necho /System/Applications/TextEdit.app\n' > "$T/ra/mdfind"
printf '#!/bin/sh\nexit 0\n' > "$T/ra/darkmode"
chmod +x "$T/ra"/*
printf 'app com.apple.TextEdit\nstate s\n  sh cat > /dev/null\n  sh touch %s/ra/marker\n' "$T" > "$T/ra/t.corpus"
PATH="$T/ra:$PATH" DM="$T/ra/darkmode" ART_TMPDIR="$T/ra/tmp" LAUNCH=0 SETTLE=0 sh "$G/vm/run-app.sh" "$T/ra/t.corpus" "$T/ra/out" >/dev/null 2>&1
[ -e "$T/ra/marker" ] && ok "a shell step leaves later steps alone" || bad "a shell step swallowed the next one"

# --- run-app, switching-vm: no darkmode built -> one line saying how to build it, nothing run
for s in run-app switching-vm; do
    rm -f "$T/ra/marker"
    PATH="$T/ra:$PATH" DM="$T/ra/no-darkmode" ART_TMPDIR="$T/ra/tmp" LAUNCH=0 SETTLE=0 sh "$G/vm/$s.sh" "$T/ra/t.corpus" "$T/ra/out-$s" TextEdit > "$T/ra/$s.log" 2>&1
    rc=$?
    if [ $rc != 0 ] && [ ! -e "$T/ra/marker" ] && [ "$(wc -l < "$T/ra/$s.log" | tr -d ' ')" = 1 ] && grep -q 'build it first' "$T/ra/$s.log"
    then ok "$s: no darkmode -> build it first"; else bad "$s: no darkmode: exit $rc" "$(cat "$T/ra/$s.log")"; fi
done

# --- run-app: a sheet (captured by screencapture -l as its whole parent) is dropped
mkdir -p "$T/rb"; for f in "$T/ra"/*; do [ -f "$f" ] && cp "$f" "$T/rb/"; done
printf '#!/bin/sh\necho 123\n' > "$T/rb/pgrep"
printf '#!/bin/sh\nprintf "Doc\\t1\\t0 0 100 100\\nwin1\\t2\\t10 10 50 10\\n"\n' > "$T/rb/winlist"
printf '#!/bin/sh\nfor a; do f=$a; done\n"%s/analyze" --synth dark2x "$f"\n' "$G" > "$T/rb/screencapture"
chmod +x "$T/rb"/*
printf 'app com.apple.TextEdit\nstate s\n  wait 0\n' > "$T/rb/t.corpus"
PATH="$T/rb:$PATH" WINLIST="$T/rb/winlist" DM="$T/rb/darkmode" ART_TMPDIR="$T/rb/tmp" LAUNCH=0 SETTLE=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/rb/out" > "$T/rb/log" 2>&1
w=$(cut -f1 "$T/rb/out/s/windows.txt" | tr '\n' ' ')
[ "$w" = "Doc " ] && [ ! -e "$T/rb/out/s/win1.dark.png" ] && ok "a sheet's capture (its parent) is not scored twice" || bad "sheet kept: '$w'" "$(cat "$T/rb/log")"

# --- run-app: after a switch, a window is captured once it stops changing
mkdir -p "$T/rc"; for f in "$T/rb"/*; do [ -f "$f" ] && cp "$f" "$T/rc/"; done
printf '#!/bin/sh\nprintf "Doc\\t1\\t0 0 100 100\\n"\n' > "$T/rc/winlist"
printf '#!/bin/sh\nn=$(( $(cat %s/rc/cnt 2>/dev/null || echo 0) + 1 )); echo $n > %s/rc/cnt\nfor a; do f=$a; done\ncase $n in 2) k=half2x ;; *) k=dark2x ;; esac\n"%s/analyze" --synth $k "$f"\n' "$T" "$T" "$G" > "$T/rc/screencapture"
chmod +x "$T/rc"/*
PATH="$T/rc:$PATH" WINLIST="$T/rc/winlist" DM="$T/rc/darkmode" ART_TMPDIR="$T/rc/tmp" LAUNCH=0 SETTLE=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/rc/out" > "$T/rc/log" 2>&1
v=$("$G/analyze" --probe "$T/rc/out/s/Doc.dark.png" 150 100 2>&1)
[ "$v" = 0.1608 ] && ok "a window still redrawing is captured when it settles" || bad "captured mid-redraw (probe $v)" "$(cat "$T/rc/log")"

# --- run-app: the menu bar's strip beside each mode's captures (not scored: not in windows.txt)
mkdir -p "$T/re"; for f in "$T/rb"/*; do [ -f "$f" ] && cp "$f" "$T/re/"; done
printf '#!/bin/sh\necho "$*" >> %s/re/sc-args\nfor a; do f=$a; done\n"%s/analyze" --synth dark2x "$f"\n' "$T" "$G" > "$T/re/screencapture"
printf '#!/bin/sh\ncase "$*" in *desktop*) echo "0, 0, 1280, 800" ;; esac\nexit 0\n' > "$T/re/osascript"
chmod +x "$T/re"/*
PATH="$T/re:$PATH" WINLIST="$T/re/winlist" DM="$T/re/darkmode" ART_TMPDIR="$T/re/tmp" LAUNCH=0 SETTLE=0 STEADY=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/re/out" > "$T/re/log" 2>&1
[ -e "$T/re/out/s/menubar.light0.png" ] && [ -e "$T/re/out/s/menubar.dark.png" ] && [ -e "$T/re/out/s/menubar.light1.png" ] \
    && ok "the menu bar's strip in each mode" || bad "no menu bar strips: $(ls "$T/re/out/s" | tr '\n' ' ')" "$(cat "$T/re/log")"
grep -q -- '-R0,0,1280,22 ' "$T/re/sc-args" && ok "the strip: the screen's width, 22 pt tall" || bad "strip args" "$(cat "$T/re/sc-args")"
grep -q menubar "$T/re/out/s/windows.txt" && bad "the strip is listed as a window" || ok "the strip is not a window to score"

# --- run-app: each state launched light, then launched dark (the switch score's references)
mkdir -p "$T/rf"; for f in "$T/rb"/*; do [ -f "$f" ] && cp "$f" "$T/rf/"; done
printf '#!/bin/sh\nprintf "Doc\\t1\\t0 0 100 100\\n"\n' > "$T/rf/winlist"
printf '#!/bin/sh\necho "$1" >> %s/rf/dm-calls\n' "$T" > "$T/rf/darkmode"
cp "$T/re/osascript" "$T/rf/osascript"   # the screen's width, for the bar's strip
chmod +x "$T/rf"/*
PATH="$T/rf:$PATH" WINLIST="$T/rf/winlist" DM="$T/rf/darkmode" ART_TMPDIR="$T/rf/tmp" LAUNCH=0 SETTLE=0 STEADY=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/rf/out" > "$T/rf/log" 2>&1
calls=$(tr '\n' ' ' < "$T/rf/dm-calls" 2>/dev/null)
[ "$calls" = "light dark light dark light dark light " ] && ok "launched light, then launched dark, ending light" || bad "darkmode calls: '$calls'" "$(cat "$T/rf/log")"
missing=""; for m in light0 dark light1 dark0 light2 dark2; do [ -e "$T/rf/out/s/Doc.$m.png" ] || missing="$missing $m"; done
[ -z "$missing" ] && ok "every capture of both passes" || bad "missing captures:$missing" "$(ls "$T/rf/out/s")"
[ -e "$T/rf/out/s/menubar.dark0.png" ] && ok "the bar's strip launched dark too" || bad "no menubar.dark0.png"
[ -e "$T/rf/out/s/pass2.txt" ] && ok "the state records its launched-dark pass" || bad "no pass2.txt"
# a window of the first pass that the second does not find: not captured, reported
printf '#!/bin/sh\nif [ -e %s/rf/second ]; then printf "Other\\t9\\t0 0 100 100\\n"; else touch %s/rf/second; printf "Doc\\t1\\t0 0 100 100\\n"; fi\n' "$T" "$T" > "$T/rf/winlist"
rm -f "$T/rf/second"
PATH="$T/rf:$PATH" WINLIST="$T/rf/winlist" DM="$T/rf/darkmode" ART_TMPDIR="$T/rf/tmp" LAUNCH=0 SETTLE=0 STEADY=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/rf/out2" > "$T/rf/log2" 2>&1
grep -q "Doc: not found launched dark" "$T/rf/log2" && [ ! -e "$T/rf/out2/s/Doc.dark0.png" ] && [ ! -e "$T/rf/out2/s/Other.dark0.png" ] \
    && ok "a window not found launched dark is reported, none invented" || bad "second pass matching" "$(cat "$T/rf/log2"; ls "$T/rf/out2/s")"

# --- run-app: with PROBE set, the view tree is taken while the app is dark
mkdir -p "$T/rd"; for f in "$T/rb"/*; do [ -f "$f" ] && cp "$f" "$T/rd/"; done
printf '#!/bin/sh\necho "$1" > %s/rd/mode\n' "$T" > "$T/rd/darkmode"
printf '#!/bin/sh\necho "tree of $1 ($2) while $(cat %s/rd/mode)" > "$3"\n' "$T" > "$T/rd/probe"
chmod +x "$T/rd"/*
PATH="$T/rd:$PATH" PROBE="$T/rd/probe" WINLIST="$T/rd/winlist" DM="$T/rd/darkmode" ART_TMPDIR="$T/rd/tmp" LAUNCH=0 SETTLE=0 STEADY=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/rd/out" > "$T/rd/log" 2>&1
[ "$(cat "$T/rd/out/s/viewtree.txt" 2>/dev/null)" = "tree of 123 (com.apple.TextEdit) while dark" ] && ok "PROBE: the view tree, taken while dark" || bad "PROBE: viewtree.txt '$(cat "$T/rd/out/s/viewtree.txt" 2>/dev/null)'" "$(cat "$T/rd/log")"
printf '#!/bin/sh\nexit 1\n' > "$T/rd/probe"
PATH="$T/rd:$PATH" PROBE="$T/rd/probe" WINLIST="$T/rd/winlist" DM="$T/rd/darkmode" ART_TMPDIR="$T/rd/tmp" LAUNCH=0 SETTLE=0 STEADY=0 sh "$G/vm/run-app.sh" "$T/rb/t.corpus" "$T/rd/out2" > "$T/rd/log" 2>&1
[ -e "$T/rd/out2/s/Doc.light1.png" ] && grep -q "no view tree" "$T/rd/log" && ok "PROBE: a failed probe is reported, the run goes on" || bad "PROBE failure" "$(cat "$T/rd/log")"
[ -e "$T/rd/out2/s/viewtree.txt" ] && bad "PROBE failure left a viewtree.txt" || ok "PROBE failure leaves no viewtree.txt"

# --- probe.sh: asks again until the tree appears, removes the probe dylib
P="$T/pi"; mkdir -p "$P/bin" "$P/mip" "$P/tmp/com.example.app"
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && { touch "$2"; }; shift; done\n' > "$P/bin/cc"
printf '#!/bin/sh\nn=$(( $(cat %s/n 2>/dev/null || echo 0) + 1 )); echo $n > %s/n\nls %s/mip > %s/mip-during\n[ $n -ge 2 ] && echo "TREE" > %s/tmp/com.example.app/viewtree-$1.txt\nexit 0\n' "$P" "$P" "$P" "$P" "$P" > "$P/bin/post"
chmod +x "$P/bin"/*
out=$(PATH="$P/bin:$PATH" SUDO= CC=cc POST="$P/bin/post" MIPDIR="$P/mip" APPTMP="$P/tmp" WAIT=1 sh "$G/vm/probe.sh" 4242 com.example.app "$P/out.txt" 2>&1); st=$?
[ $st -eq 0 ] && [ "$(cat "$P/out.txt" 2>/dev/null)" = TREE ] && ok "probe: asked again when the first ask comes to nothing" || bad "probe retry (exit $st)" "$out"
grep -q '^dmgate-vt-viewtree.dylib$' "$P/mip-during" && ok "probe: the dylib sits in the MIP dir while asked" || bad "probe: no dylib in the MIP dir" "$(cat "$P/mip-during" 2>/dev/null)"
[ -z "$(ls "$P/mip")" ] && ok "probe: its dylib removed afterwards" || bad "probe left: $(ls "$P/mip")"
[ ! -e "$P/tmp/com.example.app/viewtree-4242.txt" ] && ok "probe: the app's copy removed" || bad "probe left the app's copy"
printf '#!/bin/sh\nexit 0\n' > "$P/bin/post"; rm -f "$P/out.txt"
out=$(PATH="$P/bin:$PATH" SUDO= CC=cc POST="$P/bin/post" MIPDIR="$P/mip" APPTMP="$P/tmp" WAIT=1 TRIES=2 sh "$G/vm/probe.sh" 4242 com.example.app "$P/out.txt" 2>&1); st=$?
[ $st -ne 0 ] && [ ! -e "$P/out.txt" ] && [ -z "$(ls "$P/mip")" ] && ok "probe: gives up after TRIES, clean" || bad "probe give-up (exit $st)" "$out"

# --- the crasher fixture leaves other alerts alone (stub pgrep/killall/winlist)
C="$T/cr"; mkdir -p "$C/bin" "$C/home/Library/Logs/DiagnosticReports"
printf '#!/bin/sh\necho 77\n' > "$C/bin/pgrep"
printf '#!/bin/sh\necho "killall $*" >> %s/log\n' "$C" > "$C/bin/killall"
printf '#!/bin/sh\nexit 0\n' > "$C/bin/pkill"
printf '#!/bin/sh\nprintf "win1\\t5\\t1 1 400 200\\n"\n' > "$C/bin/winlist-alert"
printf '#!/bin/sh\nexit 0\n' > "$C/bin/winlist-none"
chmod +x "$C/bin"/*
out=$(PATH="$C/bin:$PATH" WINLIST="$C/bin/winlist-alert" sh "$G/corpus/fixtures/crasher.setup.sh" 2>&1); st=$?
[ $st -ne 0 ] && echo "$out" | grep -q "another alert" && ok "crasher setup refuses while another alert shows" || bad "crasher setup ran over an alert (exit $st)" "$out"
: > "$C/log"; PATH="$C/bin:$PATH" HOME="$C/home" sh "$G/corpus/fixtures/crasher.teardown.sh"
grep -q UserNotificationCenter "$C/log" && bad "crasher teardown killed alerts with no crash of ours" || ok "crasher teardown leaves alerts alone without our crash"
touch "$C/home/Library/Logs/DiagnosticReports/dmgate-Crasher_2026-11-28-1_vm.crash"
: > "$C/log"; PATH="$C/bin:$PATH" HOME="$C/home" sh "$G/corpus/fixtures/crasher.teardown.sh"
grep -q UserNotificationCenter "$C/log" && ok "crasher teardown dismisses our crash's dialog" || bad "crasher teardown left our dialog"

# --- the keychain fixture leaves other keychains alone (a stub security)
mkdir -p "$T/kc"
cat > "$T/kc/security" <<'K'
#!/bin/sh
echo "$*" >> "$KC_LOG"
case $1 in
  list-keychains) [ "$*" = "list-keychains -d user" ] && printf '%s\n' "$KC_LIST" ;;
esac
exit 0
K
chmod +x "$T/kc/security"
export KC_LOG="$T/kc.log"
: > "$KC_LOG"
KC_LIST='    "/Users/u/Library/Keychains/login.keychain"
    "/Users/u/Library/Keychains/My Work.keychain"' PATH="$T/kc:$PATH" HOME=/nonexistent sh "$G/corpus/fixtures/keychain.teardown.sh"
grep -q -- "-s" "$KC_LOG" && bad "teardown without dmgate-Keychain rewrote the search list" "$(cat "$KC_LOG")" || ok "teardown without dmgate-Keychain leaves the list"
: > "$KC_LOG"
KC_LIST='' PATH="$T/kc:$PATH" HOME=/nonexistent sh "$G/corpus/fixtures/keychain.teardown.sh"
grep -q -- "-s" "$KC_LOG" && bad "teardown with an unreadable list rewrote it" "$(cat "$KC_LOG")" || ok "teardown with an unreadable list leaves it"
: > "$KC_LOG"
cat > "$T/kc/expect.sh" <<'E'
for a in "$@"; do printf '[%s]' "$a"; done; echo
E
KC_LIST='    "/Users/u/Library/Keychains/login.keychain"
    "/Users/u/Library/Keychains/My Work.keychain"
    "/nonexistent/Library/Keychains/dmgate-Keychain.keychain"' PATH="$T/kc:$PATH" HOME=/nonexistent sh "$G/corpus/fixtures/keychain.teardown.sh"
cat > "$T/kc/security" <<'K'
#!/bin/sh
for a in "$@"; do printf '[%s]' "$a"; done >> "$KC_LOG"; echo >> "$KC_LOG"
[ "$*" = "list-keychains -d user" ] && printf '%s\n' "$KC_LIST"
exit 0
K
: > "$KC_LOG"
KC_LIST='    "/Users/u/Library/Keychains/login.keychain"
    "/Users/u/Library/Keychains/My Work.keychain"
    "/nonexistent/Library/Keychains/dmgate-Keychain.keychain"' PATH="$T/kc:$PATH" HOME=/nonexistent sh "$G/corpus/fixtures/keychain.teardown.sh"
grep -qF '[list-keychains][-d][user][-s][/Users/u/Library/Keychains/login.keychain][/Users/u/Library/Keychains/My Work.keychain]' "$KC_LOG" \
    && ok "teardown drops only dmgate-Keychain, spaces kept" || bad "teardown's new list" "$(cat "$KC_LOG")"

# --- the VM, through a stub ssh
mkdir -p "$T/bin"
cat > "$T/bin/ssh" <<'S'
#!/bin/sh
echo "ARGS $*" >> "$STUB_LOG"
case "$*" in
  *"tar xf"*) cat > /dev/null ;;   # an upload: its archive (this tree, corpus.sh among it) is not logged
  *) sed 's/^/IN /' >> "$STUB_LOG" ;;
esac
case "$*" in
  *"-- mip-turn"*) [ -n "${STUB_SWITCH:-}" ] && exit 3; exit 0 ;;
  *"-- session"*) [ -n "${STUB_DROP:-}" ] && exit 255; exit 0 ;;
esac
exit 0
S
chmod +x "$T/bin/ssh"
printf 'true\n' > "$T/corpus/fixtures/docs.setup.sh"; printf 'true\n' > "$T/corpus/fixtures/docs.teardown.sh"
export STUB_LOG="$T/ssh.log"
: > "$STUB_LOG"
out=$(PATH="$T/bin:$PATH" STUB_SWITCH=1 VM=nonexistent-host CORPUS_DIR="$T/corpus" sh "$G/corpus.sh" textedit 2>&1); st=$?
[ $st -eq 3 ] && ok "not our turn: exit 3" || bad "not our turn: exit $st" "$out"
[ "$(grep -ac '^ARGS' "$STUB_LOG")" = 1 ] && ok "not our turn: VM untouched" || bad "not our turn: ssh calls" "$(cat "$STUB_LOG")"

: > "$STUB_LOG"
PATH="$T/bin:$PATH" STUB_DROP=1 VM=stub CORPUS_DIR="$T/corpus" OUT="$T/out1" sh "$G/corpus.sh" textedit >/dev/null 2>&1; st=$?
[ $st -ne 0 ] && ok "a dropped run fails" || bad "a dropped run exit 0" "$(cat "$STUB_LOG")"
after=$(sed -n '/-- session/,$p' "$STUB_LOG" | grep -a '^ARGS' | sed 1d)
echo "$after" | grep -q -- "-- leftovers" && ok "a dropped run still tries to clean up" || bad "no cleanup after a dropped run" "$after"
: > "$STUB_LOG"
PATH="$T/bin:$PATH" VM=stub CORPUS_DIR="$T/corpus" OUT="$T/out2" sh "$G/corpus.sh" textedit >/dev/null 2>&1
A=$(grep -a '^ARGS' "$STUB_LOG")
first_td=$(echo "$A" | grep -n -- "-- teardown docs" | head -1 | cut -d: -f1)
first_rm=$(echo "$A" | grep -n -- "-- leftovers" | head -1 | cut -d: -f1)
first_up=$(echo "$A" | grep -n "tar xf" | head -1 | cut -d: -f1)
lo=$(sed -n '/^ARGS.*-- leftovers/,/^ARGS/p' "$STUB_LOG")
for want in "rm -rf /tmp/dmgate" "coverage" "light" "dm-coverage-" "dm-widgets"; do
    echo "$lo" | grep -q -- "$want" && ok "leftovers step: $want" || bad "leftovers step lacks '$want'" "$lo"
done
if [ -n "$first_td" ] && [ -n "$first_rm" ] && [ -n "$first_up" ] && [ "$first_td" -lt "$first_rm" ] && [ "$first_rm" -lt "$first_up" ] && [ "$first_td" = 2 ]; then
    ok "next run: teardowns, then rm -rf /tmp/dmgate, before anything else"
else
    bad "next run order (teardown $first_td, rm $first_rm, upload $first_up)" "$(cat "$STUB_LOG")"
fi

: > "$STUB_LOG"
PATH="$T/bin:$PATH" VM=stub CORPUS_DIR="$T/corpus" OUT="$T/out3" sh "$G/corpus.sh" --probe textedit >/dev/null 2>&1
ses=$(sed -n '/^ARGS.*-- session/,/^ARGS/p' "$STUB_LOG")
echo "$ses" | grep -q "viewtree-post" && echo "$ses" | grep -q 'PROBE=' && ok "--probe: the session builds the poster and sets PROBE" || bad "--probe session" "$ses"
echo "$lo" | grep -q "dmgate-vt-" && ok "leftovers step: probe dylib" || bad "leftovers step lacks probe dylibs" "$lo"
echo "$lo" | grep -q "viewtree-" && ok "leftovers step: probe trees" || bad "leftovers step lacks probe trees" "$lo"
: > "$STUB_LOG"
PATH="$T/bin:$PATH" VM=stub CORPUS_DIR="$T/corpus" OUT="$T/out4" sh "$G/corpus.sh" textedit >/dev/null 2>&1
ses=$(sed -n '/^ARGS.*-- session/,/^ARGS/p' "$STUB_LOG")
echo "$ses" | grep -q "ARGS.*-- session.*probe" && bad "without --probe the session probes" "$ses" || ok "without --probe, no probe"
inst=$(echo "$ses" | grep -n "cp -R [^ ]*DarkMode.bundle" | head -1 | cut -d: -f1)
re=$(echo "$ses" | grep -n "killall SystemUIServer NotificationCenter Dock" | head -1 | cut -d: -f1)
[ -n "$inst" ] && [ -n "$re" ] && [ "$inst" -lt "$re" ] && ok "the session restarts the system processes after installing the payload" \
    || bad "system processes not restarted after the install (install $inst, restart $re)" "$ses"

[ $fail -eq 0 ] && echo "CORPUS OK" || echo "CORPUS FAIL"
exit $fail
