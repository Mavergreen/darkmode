# Native Mojave Dark Mode, measured

The oracle for darkmode (since 2026-12-09): what native Dark Mode does on
macOS 10.14.6 (18G9323), for controls and colours as for whole apps. When
you wonder what something should look like or do in dark, look here first.
The host's modern macOS is a fallback only, for what this can't show.

Measured 2026-12-09 by the kit in `gates/mojave/` (`run.sh`: catalogue,
reference, bar, native) on a 10.14.6 VM in Virtual Intel Mac (QEMU).

## What's here

| Path | What |
|---|---|
| `apps-macos-10.14.6.txt` | **The apps reference** (`gates/README.md`, "The apps reference"): per corpus app and state, native's worst window's `light_area` and `low_contrast_text`. |
| `apps/scores.txt` | Every window's scores, as `corpus.sh` writes them, `restore` and `switch` included. |
| `apps/<app>/<state>/` | `run-app.sh`'s captures of each window: `light0`, `dark`, `light1` (launched light, switched, switched back), then `dark0`, `light2`, `dark2` (launched dark, switched, switched back); `windows.txt`, the menu bar strip, `crash.txt`. |
| `controls/` | The class gate's catalogue drawn by Mojave itself (`reference.sh`): `report.txt` (each rule against Mojave), `values.txt` (every probe, dark and light), the renders and `contact-sheet.png`. |
| `bar/` | `bar.sh`: the menu bar strip, the Dock and the whole screen over black, grey and white desktops, light and dark; TextEdit's Edit menu open (items, enabled states, bounds) in `bar.txt`. |
| `settings.txt` | What the run ran under. |
| `../catalogues/macos-10.14.6.dark` | Mojave's named colours in DarkAqua (`reference/dump`). |

## Conditions

- Appearance at the Mac's defaults: accent and highlight default, Reduce
  Transparency and Increase Contrast off, en_US. Mojave's default desktop,
  except `bar/`'s own grounds.
- Retina: 2880 x 1800 looking like 1440 x 900, so app captures are **2x**;
  the 10.9 VM captures at 1x. The scores are fractions of a window's area, so
  scale mostly washes out; pixel comparisons need a resize.
- Graphics: Apple's paravirtualized GPU ("Apple Paravirtualized Graphics
  Device", Metal supported), so Mojave composites as on a Mac with a GPU.
  (An earlier version of this file said there was no acceleration: wrong.)

## Findings to act on

1. **14 of the class gate's 55 rules disagree with Mojave** (`controls/report.txt`).
   They were taken from modern macOS. Re-derive each from Mojave's value in
   `controls/values.txt`; never widen a tolerance to make one pass. Then fix
   the payload where it fails the new rule.
   - Faces are lighter on Mojave: push button, help button, pop-up, combo box
     button, segmented controls, all 0.396 (rules expect ~0.25 over the surface).
   - Segmented selected 0.600 (rule ~0.35); textured segmented glyph 0.545 (rule > 0.75).
   - Combo box field and search field wells 0.235 against a 0.196 surface
     (rules want them darker than the surface).
   - **Legacy scrollers drew light** (track 0.761, knob 0.980) in DarkAqua
     offscreen, and that is the probe's fault, not Mojave's. Measured on
     screen (2026-12-12: a titled DarkAqua window, an NSScrollView with a
     legacy vertical scroller, captured with CGWindowListCreateImage over
     Mojave's default desktop): **track 0.17, knob 0.42** (window 0.17,
     tinted by the desktop); light: track 0.98, knob 0.76. So the track rule
     (0.165 +- 0.04) stands and the knob rule (0.61 +- 0.06) is too light.
2. **The ceilings are placeholders.** `margin`, `noise` and `ceiling` are
   `gates/README.md`'s example values, and native itself exceeds
   `low_contrast_text=0.10` in many states (TextEdit 0.58, Mail 0.54,
   Calendar week 0.64, Preview 0.98: a photo). TextEdit's capture is right;
   its window is not key, so Mojave greys all its controls. The maintainer
   sets the ceilings from these numbers.
3. **Native doesn't switch live as cleanly as it launches.** `switch` (a
   switched window against the one launched in that mode) is up to 0.19 in
   Finder's column view, 0.24 for Preview's photo, 0.096 for TextEdit's
   Save. Weigh that before holding the payload's switching to a tighter bar
   than Mojave meets.
4. **Mojave crashed twice by itself** (crash reports in the run, not kept):
   - System Preferences' General pane service, in AppKit's own
     appearance-change handling (`-[NSSystemAppearanceProxy
     _systemAppearanceDidChange]`); `sysprefs general switch=1.0000` is that
     crash.
   - Finder, in IconServices' icon cache, in icon view, in one run of three;
     `apps/finder/` is a later run's, without it.

## Gaps

- **No crash dialog.** This Mac is set never to show one
  (`com.apple.CrashReporter DialogType none`), and turning it on for one try
  still showed none. `crashdialog` is not in the reference.
- Only the corpus's apps and states. Anything else has no Mojave answer
  here: say so in your notes and use the closest thing that is.
