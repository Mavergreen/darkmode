# Survey: Mojave's General pane, for 10.9's Dark Mode row

Date: 2026-12-14. Method: the Mojave VM (10.14.6, 18G9323), System Preferences
opened on General (`set current pane to pane id "com.apple.preference.general"`)
and captured on screen with `screencapture -o -l <window>` over ssh (the
console user's session answers ssh directly; the window id from
`CGWindowListCopyWindowInfo`). The screen is 1440 x 900 points at 2x, so each
capture is 2 pixels a point. UI scripting was refused there ("osascript is not
allowed assistive access", -1719) and an Accessibility grant cannot be given
over ssh, so the frames below were measured from the 2x captures, not read
from the accessibility tree: each control's extent is the run of pixels that
differ from the window background (over 6%), halved to points. They are good
to half a point, and they measure what is drawn (a radio's visible circle, a
pop-up's bezel), not the control's frame.

Mojave was found in Dark (`AppleInterfaceStyle` Dark). It was captured in
dark, switched to light (System Events, `appearance preferences`), System
Preferences quit and opened again (the open pane had not followed the switch:
its Dark thumbnail stayed selected), captured in light, then switched back to
Dark and System Preferences quit. Mojave was left in Dark, System Preferences
not running, its last pane General (it may already have been).

The captures were measured, then left out of the repo (they show Apple's UI;
spec §6 and `reference/ARTIFACTS.md`): what they showed is the text below.
regenerate: Mojave's, on the Mojave VM, as above (`screencapture -o -l <id>`,
the id from `gates/vm/winlist <System Preferences' pid>`), once in Dark and once
in Light; 10.9.5's, on the 10.9.5 VM, the pane as it is with MIP off, and the
row with `SHOTS=<dir> LANGS="en de ms" sh tests/vm/prefpane-test.sh <build-dir>`
(`<dir>/general-<lang>.png`, light, its place line the test's fake helper's),
or by hand with `darkmode dark` and the same `screencapture -o -l <id>`.

## Mojave's General pane

The window is 668 points wide, as 10.9's is. Light and dark have the same
layout (the captures differ only by the pop-ups' half-point shadow in light).
Points below: x from the window's left edge, y from the content's top (the
toolbar ends 38 points down the window).

Row order, top to bottom:

| Row | Label | Controls | y (points) |
|---|---|---|---|
| 1 | Appearance: | two thumbnails, Light and Dark, side by side, captioned under | 16.5–63.5 (thumbnails), 70–83 (captions) |
| 2 | Accent color: | eight colour dots | 101–117 |
| 3 | Highlight color: | pop-up | 130.5–151 |
| 4 | Sidebar icon size: | pop-up | 162.5–183 |
| 5 | (none) | checkbox "Automatically hide and show the menu bar" | 191–205.5 |
| | | separator | 221 |
| 6 | Show scroll bars: | three radios, stacked | 239–255, 259–275, 279–295 |
| 7 | Click in the scroll bar to: | two radios, stacked | 313–329, 333–349 |
| | | separator | 366 |
| 8 | Default web browser: | pop-up | 382.5–403 |
| | | separator | 419 |
| 9 | (none) | two checkboxes, stacked; the second's note, two lines | 436–451, 456–471; note 480.5–491, 494.5–505.5 |
| 10 | Recent items: | pop-up, then text | 522.5–543 |
| | | separator | 573 |
| 11 | (none) | checkbox "Use font smoothing when available" | 587.5–608 |

Label: "Appearance:" (Mojave has no Auto: that came with Catalina). The labels
are right-aligned, their colons ending at x 241; the controls start at x 250
(a checkbox's box, a pop-up's bezel) or 251 (a radio's circle, the first
colour dot, the Light thumbnail's ring at 250).

Spacing, centre to centre:

- one labelled row to the next (accent dots to Highlight, Highlight to Sidebar): 32;
- a pop-up to the unlabelled checkbox under it: 25.5;
- stacked radios, and stacked checkboxes: 20;
- the last radio of one labelled group to the first of the next: 34;
- a checkbox to the first line of its note: 22.25; the note's lines: 14;
- the Light thumbnail to the Dark one, left to left: 87 (70 and 68 wide, 17 apart).

Control sizes, as drawn:

- radio: a 16 x 16 circle; its title starts 3.5 after the circle (x 270.5);
- checkbox: a 14 x 14.5 box; its title starts 4 after the box (x 268);
- pop-up: 149 x 20.5 (light), 19 (dark);
- colour dot: 16 x 16, at a 24 pitch;
- appearance thumbnail: 70 x 47 (Light, with its selection ring), 68 x 47 (Dark);
- text: labels and titles in the 13-point system font (cap-to-descender 10.5);
  the note in the 11-point small system font, in the label colour (#242424 in light,
  the same as the labels), left-aligned under the checkbox's title.

## 10.9.5's General pane

Window 668 x 497. "Appearance:" is already taken: a
two-item pop-up (Blue, Graphite) with "For Buttons, Menus, and Windows" beside
it, Mojave's accent colour's ancestor. Then Highlight color and Sidebar icon
size (pop-ups), a separator, the scroll-bar radios (two NSMatrix groups), a
separator, two checkboxes and a note, Recent items, a separator, the
font-smoothing checkbox. The same columns as Mojave's: labels' colons end 4
points before the controls, the controls start at the pop-up's left edge.
Labelled rows are 32 apart, centre to centre, as on Mojave. The pane is laid
out by Auto Layout (its constraints put Apple's views back if only their
frames move).

## Ruling: the 10.9 row

```
                                                  (as built, 2026-12-20)
 Appearance:  [ Blue ▾ ]  For Buttons, Menus, and Windows       (10.9's, unchanged)
  Dark Mode:  (•) Light    ( ) Dark     ( ) Auto                (new)
                                            Switches at sunset and sunrise
                                            Using New York (Date & Time)
 Highlight color: [ Blue ▾ ]                                     (10.9's, 69 lower)
```

2026-12-20: the checkbox "Show Dark Mode in menu bar", and the menu-bar item it
showed, were dropped (the maintainer's call: the row, the `darkmode` command,
AppleScript and Auto are enough, and Mojave has no such item either). The
measurements and the ruling below stand as made; what changed is the end of
the row. Highlight color now comes under Auto's note as Mojave's Recent items
comes under the note before it: its centre 33 under the note's second line
(Mojave: 32.75). The pane grows by 69 points, not 84: as built on 10.9.5 the
window is 668 x 566 and Highlight color's centre 190 from its top (the pop-up
101 under the Appearance pop-up's). The checkbox lines below record what was
built until then.

- Order: the row comes right under 10.9's "Appearance:" pop-up, where Mojave
  has its Light/Dark choice next to its accent colour (Mojave's is above it;
  on 10.9 the pop-up keeps its place at the top), then the checkbox, unlabelled,
  as Mojave puts "Automatically hide and show the menu bar" under its pop-ups.
- Label: "Dark Mode:". Mojave's "Appearance:" is 10.9's pop-up's label already,
  and "Dark Mode" is the name the checkbox, the menu-bar item and the command
  already use. Right-aligned to "Appearance:"'s right edge, in its font and colour.
- Controls: three radios across, not thumbnails: Mojave's choice is side by
  side, and radios need no artwork of Apple's or ours. They sit at Mojave's
  thumbnail pitch, 87 points left to left, from the pop-up's left edge, so
  Light and Dark fall where Mojave's thumbnails do; Auto follows at the same
  pitch, as Catalina's third thumbnail does.
- Spacing: the radios' centre 32 below the pop-up's (a labelled row, as on
  both systems); the radios regular size (10.9's own: an 18-point frame).
- Auto's note: under Auto's title, two lines in the 11-point small system font
  at Mojave's 14-point line pitch, in the labels' colour: "Switches at sunset
  and sunrise", then the helper's place note (`AutoPlace`; truncated at the
  pane's edge, the whole of it in a tooltip). Its first line's top is 46 below
  the pop-up's centre, 5 under the radios.
- Checkbox: "Show Dark Mode in menu bar", at the pop-up's left edge, its centre
  22 under the note's second line (Mojave: a checkbox to its note, 22.25).
- The pane grows by 84 points, and every control of Apple's below the pop-up's
  row moves down as much: Highlight color then sits 26 under the checkbox,
  Mojave's 25.5 between a pop-up and the checkbox under it.

As built (10.9.5, this branch's payload, captured in light and in dark, the
place line set by hand to "Using New York (Date & Time)"): the window is
668 x 581. Centres, from the window's top: the pop-up 89, the radios 121,
the note's lines 143 and 157 (under Auto's title), the checkbox 179,
Highlight color 205. The labels' colons line up; in dark the row draws like
the rest of the pane (light text, the radios' and checkbox's dark artwork).

## The row in 10.9's other localizations

Appearance.prefPane has 32 localizations besides English. System Preferences
was opened in each, by launch argument only (`-AppleLanguages '(<lang>)'`;
the user's languages untouched), with this payload. The row was there in
every one, below the two-item pop-up, inside the window and over nothing of
Apple's (`tests/vm/prefpane-test.sh`, `localized_rows`, with
`LANGS` set to all 32; by default it runs de, fr, ru, ja and ms).

- Malay (ms) is the one localization where a view of the pop-up's row reaches
  below the pop-up: the caption "Untuk Butang, Menu dan Tetingkap", one line
  drawn in a frame two lines tall, ends 9 points under the pop-up. The first
  rule (a view may end at most 4 points under the pop-up) refused that pane, so
  the row was missing. The rule now goes by what stays in the row: a view
  whose centre is at the pop-up's row or above stays, however far down it
  reaches, and the row starts under the lowest of them. In Malay the caption
  ends 1 point above the row's top, so nothing moves. A view that would move
  down with what is below yet begins in the row or above it (a box or a
  separator beside the pop-up) is still an unexpected layout: no row.
- Italian ("Documenti, app e server", past the right edge) and Turkish ("Kenar
  çubuğu simge boyutu:", 2 points past the left edge) have labels of Apple's
  outside the window's sides. That is 10.9's own layout: the row moves nothing
  sideways.
- The row's own strings are English in every localization.

German and Malay were also captured with the row, in light (`SHOTS`, above):
the row sat under the pop-up as in English, its strings English.
