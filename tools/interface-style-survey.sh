#!/bin/sh
# platform: macOS-only -- the modern Mac host, drives the 10.9 VM over ssh
# tools/interface-style-survey.sh — does Apple's global AppleInterfaceStyle
# key, set alone and with MIP off, change or break any app on the 10.9 VM?
#   sh tools/interface-style-survey.sh > survey.txt      (progress on stderr)
# On the VM, with MIP switched off (/usr/share/mip/disabled present; else
# exit 3, VM untouched), for each app named by gates/corpus/*.corpus (every
# state of it) and each LSUIElement app in /Applications and ~/Applications:
# the app launched fresh twice, once with the key absent and once with
# `defaults write -g AppleInterfaceStyle Dark`, and its windows and the menu
# bar strip captured. Corpus apps run through gates/vm/run-app.sh, whose
# "darkmode" tool (its DM hook) is a stub that only sets or deletes the key;
# its launched-light captures (light0) and launched-dark captures (dark0)
# are the two launches compared. LSUIElement apps have a whole-screen
# capture each launch. New crash reports are collected. It works in its own
# /tmp/dm-survey on the VM, and quits only the processes it started.
# Output, one line per app:  <app> <verdict> [detail]
#   same              no pixel differs (live content, seen differing between
#                     two captures of one launch, is ignored)
#   status-icon-only  pixels differ only in the menu bar's right half,
#                     outside the clock (x 1250-1350 pt): a status item
#   differs           a window or the menu bar's left half differs: the
#                     bounding boxes (pixels, x,y,w,h) follow, per state
#   crash             a crash report written while the key was set
#   no-data           nothing was compared (no window appeared, or not run)
# Ends by putting the mode back as it was found, light (`darkmode light` when
# darkmode is installed, so running apps and a helper hear it; else the key
# deleted) and removing /tmp/dm-survey on the VM.
# Env: VM (default mavericks), OUT (results kept here; default
# $TMPDIR/interface-style-survey-<time>), APPS (corpus apps to run, default
# all), CONTROL=1 (the stub never sets the key: both launches have it absent,
# so any difference reported is noise, not the key).
set -u
G=$(cd "$(dirname "$0")/.." && pwd)
VM=${VM:-mavericks}
SSH="ssh -o ClearAllForwardings=yes $VM"
OUT=${OUT:-${TMPDIR:-/tmp}/interface-style-survey-$(date +%Y%m%d-%H%M%S)}
mkdir -p "$OUT" || exit 1
say() { echo "survey: $*" >&2; }

# light and Auto off, with no Dark Mode helper to switch it during the run: what restore() puts back
$SSH sh -s -- preflight <<'REMOTE'
[ -e /usr/share/mip/disabled ] || { echo "survey: MIP is not switched off (/usr/share/mip/disabled)" >&2; exit 3; }
defaults read -g AppleInterfaceStyle >/dev/null 2>&1 && { echo "survey: AppleInterfaceStyle is already set" >&2; exit 3; }
[ "$(defaults read -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null)" != 1 ] || { echo "survey: Auto is on" >&2; exit 3; }
pgrep -x "Dark Mode" >/dev/null && { echo "survey: a Dark Mode helper is running" >&2; exit 3; }
exit 0
REMOTE
st=$?
[ $st -eq 0 ] || exit $st

apps=; fixtures=
for f in "$G"/gates/corpus/*.corpus; do
    a=$(basename "$f" .corpus)
    case " ${APPS:-$a} " in *" $a "*) ;; *) continue ;; esac
    apps="$apps $a"
    for x in $(sh "$G/gates/vm/steps.sh" plan "$f" | sed -n 's/^FIXTURE //p'); do
        case " $fixtures " in *" $x "*) ;; *) fixtures="$fixtures $x" ;; esac
    done
done

# Restoring the handoff state, as text run on the VM (by cleanup here, and by
# the VM half's own traps): stop the survey's driver processes, quit the apps
# it launched (those not running when it started, $G/before; not Finder or
# UserNotificationCenter, which stay), tear the fixtures down, put the mode
# back to light.
RF=$(mktemp "${TMPDIR:-/tmp}/survey-restore.XXXXXX") || exit 1
trap 'rm -f "$RF"' EXIT
cat > "$RF" <<'FN'
lsui_apps() {
    for ap in /Applications/*.app /Applications/*/*.app "$HOME"/Applications/*.app; do
        [ -d "$ap" ] || continue
        v=$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$ap/Contents/Info.plist" 2>/dev/null) || continue
        case $v in 1|true|YES|yes) echo "$ap" ;; esac
    done
}
started() {   # the pids of <exe> that were not running when the survey began
    for p in $(pgrep -x "$1"); do grep -qx "$p" /tmp/dm-survey/before 2>/dev/null || echo "$p"; done
}
quit_path() {   # app path: only an instance the survey started
    exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$1/Contents/Info.plist" 2>/dev/null) || return 0
    bid=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)
    case $bid in com.apple.finder|com.apple.UserNotificationCenter) return 0 ;; esac
    [ -f /tmp/dm-survey/before ] && [ -n "$(started "$exe")" ] || return 0
    osascript -e "tell application id \"$bid\" to quit" >/dev/null 2>&1
    sleep 1
    for p in $(started "$exe"); do kill -9 "$p" 2>/dev/null; done
}
restore() {
    pkill -f '/tmp/dm-survey/gates/vm' 2>/dev/null
    for f in /tmp/dm-survey/gates/corpus/*.corpus; do
        [ -f "$f" ] || continue
        bid=$(sed -n 's/^app //p' "$f" | head -1)
        [ -n "$bid" ] && quit_path "$(mdfind "kMDItemCFBundleIdentifier == '$bid'" | head -1)"
    done
    for ap in $(lsui_apps | tr ' ' '?'); do quit_path "$(echo "$ap" | tr '?' ' ')"; done
    for p in $(started dmgate-Crasher); do kill -9 "$p" 2>/dev/null; done
    for f in /tmp/dm-survey/gates/corpus/fixtures/*.teardown.sh; do [ -f "$f" ] && sh "$f"; done
    # light, as preflight found it: the key the stub set deleted, then darkmode (when there is one)
    # told light, which posts, so running apps and a helper hear it (deleting the key alone tells no
    # one, and an older darkmode on PATH may not touch the key at all)
    defaults delete -g AppleInterfaceStyle 2>/dev/null
    for dm in /usr/local/mavergreen/bin/darkmode /usr/local/bin/darkmode; do
        [ -x "$dm" ] && "$dm" light && return 0
    done
    return 0
}
FN
cleanup() {
    { cat "$RF"; echo "pkill -f 'survey-run'; restore; rm -rf /tmp/dm-survey; exit 0"; } | $SSH sh -s >/dev/null 2>&1
}
# a Ctrl-C, a hang-up or a kill leaves the VM as it was found
trap 'say "interrupted; restoring the VM"; cleanup; exit 1' INT TERM HUP
cleanup
NOX=; tar --no-xattrs -cf - -T /dev/null >/dev/null 2>&1 && NOX=--no-xattrs
(cd "$G" && COPYFILE_DISABLE=1 tar --format ustar $NOX -cf - gates) |
    $SSH 'mkdir -p /tmp/dm-survey && tar xf - -C /tmp/dm-survey' || { say "upload failed"; exit 1; }

say "running on $VM (apps:$apps + LSUIElement apps)"
{ cat "$RF"; cat <<'REMOTE'
set -u
shift   # survey-run
apps=$1 fixtures=$2 control=$3
G=/tmp/dm-survey
mkdir -p $G/out $G/bin
ps -axo pid= | tr -d ' ' > $G/before   # what ran before: restore quits only what is not here
trap restore EXIT
trap 'exit 1' HUP INT TERM
cc -O2 -framework Foundation -framework ApplicationServices -o $G/winlist $G/gates/vm/winlist.m || exit 1
# the stub for run-app.sh's DM hook: only the key; every call logged with its time
cat > $G/dm-stub <<S
#!/bin/sh
echo "\$(date +%s) \$1" >> /tmp/dm-survey/dmlog
[ -n "$control" ] && exit 0
case \$1 in
    dark) defaults write -g AppleInterfaceStyle Dark ;;
    light) defaults delete -g AppleInterfaceStyle 2>/dev/null ;;
esac
exit 0
S
chmod +x $G/dm-stub
for f in $fixtures; do sh $G/gates/corpus/fixtures/$f.setup.sh || echo "survey: fixture $f: setup failed" >&2; done
for a in $apps; do
    echo "survey: $a" >&2
    DM=$G/dm-stub WINLIST=$G/winlist SETTLE=1 STEADY=0 LAUNCH=4 \
        sh $G/gates/vm/run-app.sh $G/gates/corpus/$a.corpus $G/out/$a < /dev/null 2> $G/out/$a.err
    for c in $G/out/$a/*/crash.txt; do
        [ -f "$c" ] || continue
        : > $c.keyed
        while read -r r; do
            [ -n "$r" ] || continue
            ts=$(echo "$r" | sed 's/.*_\([0-9-]*\)_[^_]*\.crash$/\1/; s/^\(.*\)\.crash$//')
            ep=$(date -j -f "%Y-%m-%d-%H%M%S" "$ts" +%s 2>/dev/null) || ep=0
            last=$(awk -v t="$ep" '$1 <= t { m = $2 } END { print m }' $G/dmlog)
            echo "$last $r" >> $c.keyed
        done < $c
    done
done
# LSUIElement apps: whole screen, launched with the key absent and then Dark
BID() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"; }
for ap in /Applications/*.app /Applications/*/*.app "$HOME"/Applications/*.app; do
    [ -d "$ap" ] || continue
    v=$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$ap/Contents/Info.plist" 2>/dev/null) || continue
    case $v in 1|true|YES|yes) ;; *) continue ;; esac
    bid=$(BID "$ap"); exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$ap/Contents/Info.plist")
    n=$(basename "$ap" .app | tr ' ' '_'); D=$G/out/ui-$n; mkdir -p $D
    echo "survey: $n (LSUIElement)" >&2
    echo "$bid $exe" > $D/id.txt
    touch $D/.start
    for m in light dark; do
        $G/dm-stub $m; pkill -9 -x "$exe" 2>/dev/null; sleep 1
        open -b "$bid" --args -ApplePersistenceIgnoreState YES; sleep 5
        screencapture -x "$D/screen.$m.png"; sleep 3; screencapture -x "$D/screen.$m.2.png"
        osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1; sleep 1
        osascript -e "tell application id \"$bid\" to quit" >/dev/null 2>&1; sleep 2
        pkill -9 -x "$exe" 2>/dev/null; sleep 1
    done
    $G/dm-stub light
    : > $D/crash.txt.keyed
    for r in $(find "$HOME/Library/Logs/DiagnosticReports" -name "${exe}_*.crash" -newer $D/.start 2>/dev/null); do
        r=$(basename $r); ts=$(echo "$r" | sed 's/.*_\([0-9-]*\)_[^_]*\.crash$/\1/')
        ep=$(date -j -f "%Y-%m-%d-%H%M%S" "$ts" +%s 2>/dev/null) || ep=0
        echo "$(awk -v t="$ep" '$1 <= t { m = $2 } END { print m }' $G/dmlog) $r" >> $D/crash.txt.keyed
    done
done
exit 0
REMOTE
} | $SSH sh -s -- survey-run "'$apps'" "'$fixtures'" "'${CONTROL:-}'"
st=$?
[ $st -eq 0 ] || { say "the VM run failed (exit $st)"; cleanup; exit 1; }
$SSH 'cd /tmp/dm-survey/out && tar cf - .' < /dev/null | (cd "$OUT" && tar xf -) || { say "download failed"; cleanup; exit 1; }
cleanup
say "results in $OUT"

# ---- host half: compare ----
T=$(mktemp -d "${TMPDIR:-/tmp}/survey-imgdiff.XXXXXX") || exit 1
trap 'rm -rf "$T" "$RF"' EXIT
cat > "$T/imgdiff.m" <<'M'
// imgdiff <a.png> <b.png> <noise.png> <maskx0> <maskx1> <rightstart>
// Pixels (any channel off by more than 8) where a and b differ and a and
// noise do not. Prints "same", "size AxB BxC", or boxes "x,y,w,h" (8-px
// cells joined when touching) each tagged L or R (R: starts at or right of
// <rightstart> pixels; columns maskx0..maskx1 ignored; -1 = none).
#import <Cocoa/Cocoa.h>
static unsigned char *load(const char *p, int *w, int *h) {
    NSBitmapImageRep *r = [NSBitmapImageRep imageRepWithContentsOfFile:[NSString stringWithUTF8String:p]];
    if (!r) return NULL;
    *w = (int)r.pixelsWide; *h = (int)r.pixelsHigh;
    unsigned char *b = calloc(*w * *h, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(b, *w, *h, 8, *w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(c, CGRectMake(0, 0, *w, *h), r.CGImage);
    CGContextRelease(c); CGColorSpaceRelease(cs);
    return b;
}
static int diff(unsigned char *a, unsigned char *b, int i) {
    for (int k = 0; k < 3; k++) if (abs(a[i*4+k] - b[i*4+k]) > 8) return 1;
    return 0;
}
int main(int argc, char **argv) { @autoreleasepool {
    int aw, ah, bw, bh, nw = 0, nh = 0;
    unsigned char *a = load(argv[1], &aw, &ah), *b = load(argv[2], &bw, &bh);
    if (!a || !b) { printf("missing %s\n", !a ? "a" : "b"); return 0; }
    if (aw != bw || ah != bh) { printf("size %dx%d %dx%d\n", aw, ah, bw, bh); return 0; }
    unsigned char *n = argv[3][0] ? load(argv[3], &nw, &nh) : NULL;
    if (n && (nw != aw || nh != ah)) n = NULL;
    int m0 = atoi(argv[4]), m1 = atoi(argv[5]), rs = atoi(argv[6]);
    int cw = (aw + 7) / 8, ch = (ah + 7) / 8;
    int *cell = calloc(cw * ch, sizeof(int)), *minx = malloc(cw*ch*4), *miny = malloc(cw*ch*4), *maxx = malloc(cw*ch*4), *maxy = malloc(cw*ch*4);
    int any = 0;
    for (int y = 0; y < ah; y++) for (int x = 0; x < aw; x++) {
        if (x >= m0 && x <= m1) continue;
        int i = y * aw + x;
        if (!diff(a, b, i)) continue;
        if (n) {   // noise: a pixel that also moved within one launch, or beside one
            int hit = 0;
            for (int dy = -2; dy <= 2 && !hit; dy++) for (int dx = -2; dx <= 2; dx++) {
                int xx = x + dx, yy = y + dy;
                if (xx < 0 || yy < 0 || xx >= aw || yy >= ah) continue;
                if (diff(a, n, yy * aw + xx)) { hit = 1; break; }
            }
            if (hit) continue;
        }
        cell[(y/8)*cw + x/8] = 1; any = 1;
    }
    if (!any) { printf("same\n"); return 0; }
    int *lab = calloc(cw * ch, sizeof(int)), nl = 0, *stk = malloc(cw*ch*4);
    for (int c = 0; c < cw * ch; c++) {
        if (!cell[c] || lab[c]) continue;
        int sp = 0; stk[sp++] = c; lab[c] = ++nl;
        int x0 = cw, y0 = ch, x1 = 0, y1 = 0;
        while (sp) {
            int q = stk[--sp], qx = q % cw, qy = q / cw;
            if (qx < x0) x0 = qx; if (qx > x1) x1 = qx; if (qy < y0) y0 = qy; if (qy > y1) y1 = qy;
            for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
                int xx = qx + dx, yy = qy + dy;
                if (xx < 0 || yy < 0 || xx >= cw || yy >= ch) continue;
                int r = yy * cw + xx;
                if (cell[r] && !lab[r]) { lab[r] = nl; stk[sp++] = r; }
            }
        }
        printf("%d,%d,%d,%d%s ", x0*8, y0*8, (x1-x0+1)*8, (y1-y0+1)*8, (rs >= 0 && x0*8 >= rs) ? "R" : "L");
    }
    printf("\n");
    return 0;
} }
M
cc -O2 -fno-objc-arc -framework Cocoa -w -o "$T/imgdiff" "$T/imgdiff.m" || { say "cannot build the image comparer"; exit 1; }

bar_cmp() {   # dir state -> boxes of the menu bar difference, "same" if none
    a=$1/menubar.light0.png b=$1/menubar.dark0.png n=$1/menubar.light1.png
    [ -f "$a" ] && [ -f "$b" ] || { echo same; return; }
    # scale of the menu bar capture: its pixel width over 1440 pt
    pw=$(sips -g pixelWidth "$a" | awk '/pixelWidth/ {print $2}'); s=$(( pw / 1440 )); [ $s -ge 1 ] || s=1
    "$T/imgdiff" "$a" "$b" "$n" $((1250 * s)) $((1350 * s)) $((720 * s))
}
RES=$OUT/verdicts.txt; : > "$RES"
for ad in "$OUT"/*/; do
    a=$(basename "$ad")
    case $a in widgets) continue ;; esac
    verdict=same; detail=
    case $a in
    ui-*)
        crash=$(grep -c '^dark ' "$ad/crash.txt.keyed" 2>/dev/null)
        pw=$(sips -g pixelWidth "$ad/screen.light.png" 2>/dev/null | awk '/pixelWidth/ {print $2}'); s=$(( ${pw:-1440} / 1440 )); [ $s -ge 1 ] || s=1
        r=$("$T/imgdiff" "$ad/screen.light.png" "$ad/screen.dark.png" "$ad/screen.light.2.png" $((1250*s)) $((1350*s)) -1)
        [ "$r" = same ] || { verdict=differs; detail=" screen: $r"; }
        ;;
    *)
        crash=0
        [ -f "$ad/../$a.err" ] && grep -q "no app with bundle id" "$ad/../$a.err" && { detail="not run: $(head -1 "$ad/../$a.err")"; }
        for sd in "$ad"*/; do
            [ -f "$sd/windows.txt" ] || continue
            st=$(basename "$sd")
            c=$(grep -c '^dark ' "$sd/crash.txt.keyed" 2>/dev/null); crash=$((crash + ${c:-0}))
            while IFS="$(printf '\t')" read -r key geom; do
                [ -n "$key" ] || continue
                l=$sd/$key.light0.png d=$sd/$key.dark0.png
                if [ ! -f "$d" ]; then r="gone when launched with the key"; else
                    r=$("$T/imgdiff" "$l" "$d" "$sd/$key.light1.png" -1 -1 -1); fi
                [ "$r" = same ] || { verdict=differs; detail="$detail [$st/$key: $r]"; }
            done < "$sd/windows.txt"
            [ -s "$sd/windows.txt" ] || detail="$detail ($st: no windows)"
            r=$(bar_cmp "$sd")
            if [ "$r" != same ]; then
                case $r in *L*) bv=differs ;; *) bv=status-icon-only ;; esac
                [ $verdict = same ] && verdict=$bv
                [ $bv = differs ] && verdict=differs
                detail="$detail [$st/menubar: $r]"
            fi
        done
        # nothing compared is no data, never a pass
        [ -z "$(cat "$ad"/*/windows.txt 2>/dev/null)" ] && [ $verdict = same ] && verdict=no-data
        ;;
    esac
    [ "${crash:-0}" -gt 0 ] && { verdict=crash; detail="$detail [$(cat "$ad"/*/crash.txt.keyed "$ad"/crash.txt.keyed 2>/dev/null | grep '^dark ' | tr '\n' ' ')]"; }
    echo "$a $verdict$detail" | tee -a "$RES"
done
exit 0
