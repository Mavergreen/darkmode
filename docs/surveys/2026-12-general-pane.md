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

Screenshots, cropped to the window, at 1x: `2026-12-general-pane/mojave-light.png`,
`mojave-dark.png`; 10.9.5's pane as it is, `mavericks-stock.png`; and 10.9.5's
pane with the row (darkmode, this task), `mavericks-row-light.png`,
`mavericks-row-dark.png`: the 10.9.5 VM at 2x, this branch's payload, the
helper's place note set by hand for the capture (`AutoPlace` "Using New York
(Date & Time)", removed after), Light chosen in one and Dark in the other.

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

`mavericks-stock.png`. Window 668 x 497. "Appearance:" is already taken: a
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
 Appearance:  [ Blue ▾ ]  For Buttons, Menus, and Windows       (10.9's, unchanged)
  Dark Mode:  (•) Light    ( ) Dark     ( ) Auto                (new)
                                            Switches at sunset and sunrise
                                            Using New York (Date & Time)
              [x] Show Dark Mode in menu bar                    (new)
 Highlight color: [ Blue ▾ ]                                     (10.9's, 84 lower)
```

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
