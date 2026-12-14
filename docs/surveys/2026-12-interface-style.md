# Survey: does `AppleInterfaceStyle` alone harm any app on 10.9?

Date: 2026-12-14. Method: `tools/interface-style-survey.sh`, on the 10.9.5 VM
with MIP off (`/usr/share/mip/disabled` present), nothing of ours loaded.
Each app launched fresh twice, key absent and then
`defaults write -g AppleInterfaceStyle Dark`, windows and the menu-bar strip
captured, crash reports collected. Corpus apps ran every state of their
`gates/corpus/*.corpus` file through `gates/vm/run-app.sh` (its launched-light
and launched-dark captures); the four LSUIElement apps in `/Applications`
(none in `~/Applications`) got a whole-screen capture per launch. Raw
verdicts follow the definitions in the script header. A control run (the same
script, `CONTROL=1`, key never set, so both launches are light) was made for
the apps that came out `differs`.

## Table

| App | Verdict | Notes |
|---|---|---|
| Activity Monitor | differs | live process list; the control (key absent both times) differs the same way |
| Calendar (month, week) | same | |
| Contacts (card) | same | |
| Crash dialog (UserNotificationCenter) | same | no window appeared in either launch: vacuous |
| Dictionary | same | |
| Finder (icon, list, column) | differs | column state: the middle and right columns are 4 px wider in one launch; boxes identical in the control (key absent both times) |
| Font Book | same | |
| Keychain Access | same | |
| Mail | same | |
| Messages | same | |
| Preview | same | |
| System Preferences (grid, general, dock, sound) | differs | sound: the AirPlay device list's scroller and column widths, a device-discovery timing difference; the control instead differed in a 8x40 px strip in dock/grid (also timing); nothing resembling dark |
| TextEdit (new, save) | same | the save state showed no window |
| Dashboard (LSUIElement) | differs | one 88x24 px box mid-screen (a widget); the control differs in the same area |
| Launchpad (LSUIElement) | same | |
| Mission Control (LSUIElement) | differs | only the Dock's reflection strip under the icons, y 1712-1792 px; the crops are visually identical, and the control was `same` |
| Time Machine (LSUIElement) | same | |

No app crashed in either launch (no crash report written while the key was
set). No app showed a `status-icon-only` difference; none of the
LSUIElement apps in `/Applications` has a status item.

Bounding boxes (pixels, x,y,w,h, 2x scale) are in the survey's raw output,
kept with the report; the `differs` rows above summarise them.

## Verdict: keys stand

On 10.9 with nothing of ours loaded, `AppleInterfaceStyle=Dark` changes no
app's appearance and crashes none. Every `differs` is a layout or live-content
difference that appears with the key absent on both launches, or (Mission
Control, Sound) is timing noise confined to a few pixels with no colour or
theme change. Harm, by the spec's definition (a `crash`, or a `differs` in an
app that otherwise stays light), is not shown. Task 2 may store the mode under
Apple's own global key and keep the "tools written for later macOS" benefit.

Limits: the crash dialog and TextEdit's save sheet produced no window to
compare. Windows seen only in the dark launch are not compared. Apps outside
the corpus were not run (only the LSUIElement ones). Status-item frames were
approximated as "menu bar, right half, outside the clock", as no app had one.
