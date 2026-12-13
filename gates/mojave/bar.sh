#!/bin/sh
# platform: macOS-only -- runs on Mojave 10.14, the design oracle
# gates/mojave/bar.sh <out-dir> — on a 10.14+ Mac, captures for the values
# ds_menubar.c and ds_dock.c call provisional, and test_menubar's disabled
# title: the menu bar's strip and the Dock's shelf in light and dark, over
# solid black, mid-grey and white desktops (a translucent bar takes its
# colour from what is under it, so three grounds pin the veil), and an open
# menu with disabled items (TextEdit's Edit menu on an empty document). No
# measuring here: the captures come home and are measured there.
#   <out-dir>/<ground>.<mode>.menubar.png   the bar's strip, full width
#   <out-dir>/<ground>.<mode>.dock.png      the Dock, its own bounds
#   <out-dir>/<ground>.<mode>.screen.png    the whole screen, for context
#   <out-dir>/menu.<mode>.screen.png        the Edit menu open (grey ground)
#   <out-dir>/bar.txt                       bounds, items, scale, settings
# The desktop picture and the mode are put back afterwards. Needs what
# gates/native.sh needs (Accessibility; System Events, TextEdit scriptable).
set -u
[ $# -eq 1 ] || { echo "usage: $0 <out-dir>" >&2; exit 2; }
O=$1; mkdir -p "$O"; O=$(cd "$O" && pwd)
H=$(cd "$(dirname "$0")/.." && pwd)
DM="$H/vm/native-dm.sh"
se() { osascript -e "tell application \"System Events\" to $1"; }
was=$(se 'tell appearance preferences to get dark mode') || { echo "bar: cannot script System Events" >&2; exit 1; }
pic=$(se 'get picture of current desktop' 2>/dev/null)
finish() {
    [ -n "$pic" ] && se "tell every desktop to set picture to \"$pic\"" >/dev/null 2>&1
    sh "$DM" "$([ "$was" = true ] && echo dark || echo light)" >/dev/null
    osascript -e 'tell application "TextEdit" to quit saving no' >/dev/null 2>&1
}
trap finish EXIT
trap 'exit 130' INT TERM

# solid grounds, made here (no tools beyond the system's python)
for g in black:0 grey:128 white:255; do
    /usr/bin/python - "$O/ground-${g%%:*}.png" "${g#*:}" <<'PY'
import sys, zlib, struct
path, v = sys.argv[1], int(sys.argv[2]); w = h = 64
def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
raw = b"".join(b"\0" + bytes(bytearray([v, v, v] * w)) for _ in range(h))
open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
PY
done

W=$(osascript -e 'tell application "Finder" to get bounds of window of desktop' | awk -F', *' '{ print $3 }')
{
    echo "os $(sw_vers -productVersion) $(sw_vers -buildVersion)"
    echo "desktop_picture_before $pic"
    echo "screen_width_pt $W"
    echo "reduce_transparency $(defaults read com.apple.universalaccess reduceTransparency 2>/dev/null || echo default)"
    echo "accent $(defaults read -g AppleAccentColor 2>/dev/null || echo default)"
    system_profiler SPDisplaysDataType 2>/dev/null | sed -n 's/^ *Resolution: */resolution /p; s/^ *UI Looks like: */looks_like /p'
} > "$O/bar.txt"

dockrect() { se 'tell process "Dock" to get {position, size} of list 1' 2>/dev/null | tr -d ' '; }
for g in black grey white; do
    se "tell every desktop to set picture to \"$O/ground-$g.png\"" >/dev/null || echo "bar: cannot set the $g ground" >&2
    for m in light dark; do
        sh "$DM" $m >/dev/null || { echo "bar: cannot switch to $m" >&2; continue; }
        sleep 4
        screencapture -x -R"0,0,$W,22" "$O/$g.$m.menubar.png"
        r=$(dockrect)
        if [ -n "$r" ]; then
            screencapture -x -R"$r" "$O/$g.$m.dock.png"
            echo "dock $g $m $r" >> "$O/bar.txt"
        else
            echo "bar: no Dock bounds ($g $m)" >&2
        fi
        screencapture -x "$O/$g.$m.screen.png"
    done
done

# disabled titles: TextEdit's Edit menu on an empty document (Undo, Cut, Copy
# disabled), on the grey ground
se "tell every desktop to set picture to \"$O/ground-grey.png\"" >/dev/null
for m in light dark; do
    sh "$DM" $m >/dev/null || continue
    osascript -e 'tell application "TextEdit" to quit saving no' >/dev/null 2>&1; sleep 2
    open -b com.apple.TextEdit --args -ApplePersistenceIgnoreState YES; sleep 4
    se 'keystroke "n" using {command down}' >/dev/null 2>&1; sleep 2
    osascript -e 'tell application "TextEdit" to activate' >/dev/null; sleep 1
    se 'tell process "TextEdit" to click menu bar item "Edit" of menu bar 1' >/dev/null 2>&1 &
    sleep 2
    screencapture -x "$O/menu.$m.screen.png"
    echo "menu $m $(se 'with timeout of 5 seconds
tell process "TextEdit" to get {position, size} of menu 1 of menu bar item "Edit" of menu bar 1
end timeout' 2>/dev/null | tr -d ' ')" >> "$O/bar.txt"
    se 'key code 53' >/dev/null 2>&1; wait; sleep 1
    se 'tell process "TextEdit" to get {name, enabled} of menu items of menu 1 of menu bar item "Edit" of menu bar 1' 2>/dev/null |
        sed "s/^/menu_items $m /" >> "$O/bar.txt"
done
echo "bar: wrote $O"
