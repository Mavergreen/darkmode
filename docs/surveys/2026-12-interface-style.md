# Survey: does `AppleInterfaceStyle` alone harm any app on 10.9?

Date: 2026-12-14. Method: `tools/interface-style-survey.sh`, on the 10.9.5 VM
with MIP off (`/usr/share/mip/disabled` present), nothing of ours loaded.
Each app launched fresh twice, key absent and then
`defaults write -g AppleInterfaceStyle Dark`; windows and the menu-bar strip
captured; crash reports collected. The 13 corpus apps ran every state of
their `gates/corpus/*.corpus` file through `gates/vm/run-app.sh` (its
launched-light and launched-dark captures); the four LSUIElement apps in
`/Applications` (none in `~/Applications`) got a whole-screen capture per
launch. That is 17 apps. Raw output: `2026-12-interface-style/survey.txt`;
control runs (`CONTROL=1`: the key is never set, so both launches are light,
and any difference is noise, not the key): `control-1.txt` (Activity Monitor,
Finder, System Preferences and the four LSUIElement apps) and
`control-sysprefs-{1,2,3}.txt` (System Preferences and the four LSUIElement
apps, three more times). The raw files are as the script then printed them:
`differsscreen:` there is `differs screen:` (the script now puts the space).

## Table

"Script" is the survey's own verdict; a cell marked *(hand-adjusted)* is
not what the script printed (the note under the table says why), and a
parenthesised explanation is the author's reading of the captures, not
script output. "Control" says whether the same difference appeared in runs
with the key never set.

| App | Script | Control |
|---|---|---|
| Activity Monitor | differs (live process list) | reproduced (control-1) |
| Calendar (month, week) | same | |
| Contacts (card) | same | |
| Crash dialog (UserNotificationCenter) | *(hand-adjusted)* no window appeared: no data (this table was first written "same") | |
| Dictionary | same | |
| Finder (icon, list, column) | differs (column state: middle and right columns 4 px wider) | reproduced, identical boxes (control-1) |
| Font Book | same | |
| Keychain Access | same | |
| Mail | same | |
| Messages | same | |
| Preview | same | |
| System Preferences (grid, general, dock, sound) | differs (sound: list scroller and column widths) | Sound reproduced identically in control-sysprefs-3; control-sysprefs-1 differed in Sound too (another box, 1024,48,8,40) and in other states; -2 was `same` |
| TextEdit (new, save) | same; the save state showed no window | |
| Dashboard (LSUIElement) | differs (a small box mid-screen) | reproduced in every control run |
| Launchpad (LSUIElement) | same | same in every control run |
| Mission Control (LSUIElement) | differs (only the Dock's reflection strip under the icons; crops visually identical) | not in control-1; differed in control-sysprefs-1 (larger boxes, the whole screen); `same` in -2 and -3 |
| Time Machine (LSUIElement) | same | differed in control-sysprefs-3, so also noisy |

The crash dialog's Script cell was hand-adjusted (the first run's script
printed `same`; the script now prints `no-data`). Every other verdict in the
Script column is script output.

## What was shown

- Within the 17 apps run, no crash report was written while the key was set.
  (Crash detection itself was never seen to fire, because no app crashed;
  the crash dialog's own test showed no window.)
- Within the 17 apps run, no app has a third-party status item, so
  `status-icon-only` was not exercised. Status-item frames are approximated as
  "menu bar, right half, outside the clock" (and that also covers system menu
  extras).
- Five apps came out `differs` in the survey. For Activity Monitor, Finder,
  Dashboard and System Preferences' Sound state, a control run with the key
  never set reproduced the same difference (Finder's and Sound's boxes
  identical), so those are not the key. Mission Control's survey difference
  (the Dock strip) was not reproduced in `control-1` but did differ with the
  key absent in one of three further controls, and Time Machine differed once
  in a control as well. The Mission Control crops looked identical to the eye;
  that it is noise is a judgement from them plus the controls' flakiness, not
  something any run reproduced exactly.
- Nothing in any capture looked dark.

## What was not shown

The spec's main concern, third-party menu-bar apps written for Yosemite's dark
menu bar (which would draw light icons, or change other things, when the key
is present), was not tested: none is installed on the VM. The survey says
nothing about them. Also not compared: windows that appear only in the dark
launch; apps outside the corpus and outside LSUIElement. The noise filter
(a differing pixel within 2 px of one that already changed between two
captures of the same launch is ignored) could hide a real change beside a
live region.

## Decision

Not made here. The survey found no crash in the 17 apps run, and no change
that a control run (the key never set) did not also show, apart from Mission
Control's, which is judged noise from its crops and the controls' flakiness; whether that is enough to let Task 2 store the mode under
`AppleInterfaceStyle` (keeping the "tools written for later macOS" benefit),
or to use `Style` and `SwitchesAutomatically` in `dev.mavergreen.darkmode`
instead, is the maintainer's call, given that the status-item case is untested.
