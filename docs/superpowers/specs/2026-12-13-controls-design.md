# The controls, and shipping — Stage 3, part 2 (design, 2026-12-13)

Stage 3 of `2026-11-29-daily-drivable-umbrella-design.md` is switching. Part 1
(`2026-11-29-switching-design.md`) made the switch itself solid; its switching run passed on
2026-12-11. This is part 2: the ways a person switches, and the package that puts darkmode on a
Mavericks Mac in the first place.

## Intent

Today darkmode is something a developer installs with `install.sh` and switches with `darkmode
dark|light` in a shell. Someone using Mavericks day to day should instead install one package and
then find Dark Mode where later macOS puts it: a Light / Dark / Auto choice in System Preferences ▸
General, a menu-bar toggle, and AppleScript. Auto switches at sunset and sunrise, as Catalina's
does. Every control ends in the same switch part 1 proved.

## Who it is for

People who use Mavericks daily and already run MIP (most of them through Mavericks Forever, which
ships MIP and has converted its SIMBL plugins to it). The maintainer first.

## Goals

1. **One package.** A family `.pkg`, from a new product repo, installs everything darkmode needs on a
   10.9.5 Mac that has MIP, and keeps it current with its own Sparkle updater.
2. **System Preferences ▸ General.** A Light / Dark / Auto choice in Apple's General pane, where
   Mojave (Light / Dark) and Catalina (Light / Dark / Auto) have it, plus a "Show Dark Mode in menu
   bar" checkbox.
3. **Auto.** Dark from sunset to sunrise at the Mac's location; the switch waits until the user has
   been idle about a minute, as Catalina's does, so it never happens under someone's hands.
4. **A menu-bar toggle**: a status item whose menu offers Light, Dark and Auto (the current one
   checked) and opens the General pane.
5. **AppleScript.** Mojave's own syntax works:
   `tell application "System Events" to tell appearance preferences to set dark mode to true`
   (and `get dark mode`, and `not dark mode`). Scripts written for Mojave run unchanged.
6. **Every control agrees.** Changing the mode in any one of them shows at once in the others, and in
   `darkmode status`.

## Non-goals

- Distribution through Mavericks Forever (the maintainer chose our own package, 2026-12-13; offering
  it to Mavericks Forever later is a separate decision).
- A custom schedule (fixed times), unless the maintainer asks for it: Catalina's Auto has none.
- Per-app overrides (umbrella, "Revisit").
- Accent colours: 10.9's Blue / Graphite popup stays as it is, beside our row.
- Installing MIP for the user.

## Anti-goals (a failure even if it technically works)

- A switch while the user is typing or dragging because the sun set.
- A location prompt that names SystemUIServer or System Preferences instead of Dark Mode.
- A package that installs on a Mac without MIP and leaves a payload nothing loads, silently.
- Any user able to change another user's mode (today's mode file is world-writable, a dev shortcut).
- An update or uninstall that leaves apps dark with no way back, or light with a dark menu bar.
- A crash in System Preferences, System Events or SystemUIServer from this stage's code.

## Constraints

- 10.9.5, x86_64 only (family rule). The payload stays pure C over the Objective-C runtime and
  GC-neutral (System Preferences on 10.9 is garbage-collected); the helper is ordinary Objective-C.
- Family conventions (mavergreen-conventions skill): shipyard for build, packaging, the 10.9.5
  install floor, Sparkle and the compat check; cross-built on a modern runner, tested on the 10.9 VM.
  Any deviation (below: the bundle's install path) declared, with its reason.
- The MIP bundle must live where MIP looks: `/usr/share/mip/Bundles/DarkMode.bundle`.
- Nothing is pushed, no repo is created and shipyard's registry is not changed without the
  maintainer's go, each time. The product is a Mavergreen product (maintainer, 2026-12-13): the
  standing "nothing to the Mavergreen org" rule covers the grind repo, not this product.
- Tests that change the system (installing the package, LaunchAgents) run on the shared 10.9 VM only
  with the maintainer's OK, and restore the handoff state.
- Design oracle: Mojave 10.14.6 (VM) for the General pane's look and the scripting terms; Catalina's
  documented behaviour for Auto (no Catalina VM; if one appears, measure there).

## Approaches

**Where the controls live** (maintainer chose B, 2026-12-13).
- *A. All in the payload.* The pane row and the schedule both inside MIP-loaded processes (the
  schedule in SystemUIServer). No extra process, but the location prompt names SystemUIServer and a
  schedule bug can take down the menu bar.
- *B. The pane row in the payload, plus a helper (chosen).* A small background app, started at
  login, runs Auto, owns the location request and the menu-bar item. The prompt says "Dark Mode";
  a crash there harms nothing else.
- *C. Our own preference pane plus the helper.* Simplest, but not where Mojave and Catalina put the
  choice.

**Scope** (maintainer, 2026-12-13): B plus the menu-bar toggle and AppleScript, in this round.

**Distribution** (maintainer, 2026-12-13): our own package with its own updater, requiring MIP.
(Rejected: shipping inside Mavericks Forever; both, ours first.)

**Where the product lives** (maintainer, 2026-12-13): a new `Mavergreen/darkmode` repo, registered in
shipyard. (Rejected: a repo outside the org, which needs a shipyard deviation for its feed; a local
package only, which leaves updates untested.)

**Name** (maintainer, 2026-12-13): darkmode. (Considered: Darken Ship, Dogwatch, Night Watch.)

## The design

### 1. One switch, one source of truth, per user

Native Dark Mode is per user, stored in the user's global preferences. Ours moves there too, under
Apple's own keys, so tools written for later macOS read it:

- `AppleInterfaceStyle` = `Dark` in the global domain when dark, absent when light (Mojave).
- `AppleInterfaceStyleSwitchesAutomatically` = true when Auto (Catalina).
- After a change, the switcher posts the distributed notification `AppleInterfaceThemeChangedNotification`
  (as later macOS does) and our Darwin notification `dev.mavergreen.darkmode.changed`, which the
  payload already listens for. The payload reads the mode from the global domain
  (`CFPreferencesCopyAppValue(…, kCFPreferencesAnyApplication)`, after a synchronize) instead of the
  machine-wide mode file.
- One small C library (`ds_toggle.c`, grown) is the only writer: the CLI, the pane row, the helper,
  the menu item and the scripting all call it. `darkmode dark|light|auto|toggle|status` keeps working
  (`auto` is new; `status` prints `dark` or `light`, plus ` (auto)` when Auto is on).
- Auto is a setting, not a mode: with Auto on, the helper decides the mode; choosing Light or Dark by
  hand anywhere turns Auto off, as on Catalina.
- **A risk to check first:** on 10.9 nothing of Apple's reads `AppleInterfaceStyle`, but some
  third-party apps do, written for Yosemite's dark menu bar; they will draw their status icons light
  (wanted: it is the queued "third-party status items stay black" problem) and may change other
  things. The builder surveys what the corpus and common menu-bar apps do with the key set before
  committing to it. If it does harm, our own key in our own domain replaces it, and this section's
  "tools written for later macOS" benefit is dropped. *Harm (builder's call, 2026-12-13):* any crash,
  or any change beyond status-item icons in an app that otherwise stays light. Step 1 ends with the
  survey's result reported to the maintainer before step 2 builds on the keys.
- Migration (builder's call, 2026-12-13): only dev installs have the machine-wide mode file.
  Postinstall copies a dark file into the console user's setting (as that user), then removes the
  file. Other users start light. *Overridden by the maintainer (2026-12-15): "We have no users yet. No
  compatibility crud until we do." No migration: the hooks leave the file and its directory alone.*

### 2. System Preferences ▸ General

The payload, which already loads into System Preferences, adds a row to Apple's General pane when it
appears: no new pane, nothing for the user to find.

```
 Appearance:  [ Blue ▾ ]  For Buttons, Menus, and Windows      (10.9's, unchanged)
 Dark Mode:   ( ) Light   ( ) Dark   ( ) Auto                   (new)
              [x] Show Dark Mode in menu bar                    (new)
 Highlight color: …                                             (10.9's, moved down)
```

- Mojave and Catalina show the choice as thumbnails; the builder measures Mojave's General pane
  (row order, label, spacing) and follows it as closely as 10.9's pane allows. Thumbnails, if used,
  are drawn by us, not copied from Apple's artwork. The label wording follows Mojave's
  ("Appearance:" is already taken on 10.9 by Blue / Graphite; "Dark Mode:" is this design's
  placeholder, the builder's call after looking at Mojave).
- The pane grows to fit; every control of Apple's keeps working.
- The row reflects changes made elsewhere while the pane is open (it observes the notification).
- Auto's tooltip or a small note under it says "Switches at sunset and sunrise". Without a location
  (Location Services off, or no Wi-Fi), Auto still works on the fallback (section 3) and the note
  says which place it is using.
- If the pane's layout is not what the payload expects (a future update, another plugin), it adds
  nothing and logs once: the switch is still reachable from the menu bar and the CLI.

### 3. The helper: `Dark Mode.app`

A background app (`LSUIElement`), started for each user at login by a LaunchAgent, kept alive.

- **Auto.** Computes today's sunrise and sunset locally (NOAA's algorithm; no network) for the
  current location, sets a timer for the next one, and re-plans on wake from sleep, on a clock or
  time-zone change, and on a location change. When a switch falls due it waits until the user has
  been idle 60 s (HID idle time) and then switches; at login, or on wake, it applies the right mode
  at once, before the user starts working.
- **Location.** Core Location (10.9 has it, Wi-Fi based), asked for only when Auto is first turned on,
  so the prompt appears in answer to the user's own action and names Dark Mode. Coarse accuracy
  suffices; the last fix is kept so a Mac off Wi-Fi keeps its schedule. Without any fix: the city
  chosen in Date & Time ▸ Time Zone, else the time zone's reference city. (The builder finds where
  10.9 keeps those coordinates.)
- **Menu-bar item** (goal 4), shown when the checkbox is on (default: on). A monochrome template
  icon (half-filled circle), light on the dark bar like the other status items. Its menu: Light,
  Dark, Auto (checked as current), a separator, "Open General Preferences…".
- **Testable time.** The schedule takes its clock, idle time and location from injectable sources,
  so tests run a day in seconds with a fixed place.

### 4. AppleScript

Goal 5's syntax belongs to System Events. On 10.9 its dictionary's `appearance preferences` has no
`dark mode` property, so the payload, loaded into System Events, adds one: the dictionary entry
(so Script Editor shows it) and its getter and setter, which call the switch library.

- **Check first:** that MIP loads into System Events (a background-only app) and that its scripting
  registry accepts the addition. If not, the fallback is the helper's own dictionary,
  `tell application "Dark Mode" to set dark mode to true`, and goal 5 is reported as partly met.
- The helper's dictionary gets the same `dark mode` property (and `automatic` for Auto) either way:
  cheap, and it covers Auto, which Mojave's syntax cannot express.

### 5. The package

A family product: `UPSTREAM_VERSION`, `build/version.sh`, `release.yml`, shipyard via
`install@v1`, cross-built with clang22 against the 10.9 SDK, every Mach-O through the compat check.

- **Contents:** `/usr/share/mip/Bundles/DarkMode.bundle` (the payload and `fixes.plist`, as
  `mipbundle.sh` builds it today; a declared deviation from the family's `/usr/local/mavergreen/<short>`
  layout, because MIP only looks there); the helper, the `darkmode` CLI and the updater under the
  family prefix; `/Library/LaunchAgents/dev.mavergreen.darkmode.helper.plist`; `darkmode` linked into
  `/usr/local/mavergreen/bin`.
- **Preinstall** refuses without MIP (`/usr/share/mip/loader.dylib`), naming Mavericks Forever and
  MIP's page as where to get it. It also refuses a MIP older than the one tested (builder's call,
  2026-12-13): MIP's package receipt is `com.Wowfunhappy.MavMIP` (the VM's is 2026.11.27), and the
  minimum is the version the builder confirms against what Mavericks Forever installs, including that
  it loads into garbage-collected System Preferences (`MIPSupportsGC`) and, for section 4, System
  Events.
- **Postinstall** loads the LaunchAgent for the logged-in user, removes the retired injector and the
  machine-wide mode file (what `install.sh`'s migration does today), and says that apps already open
  pick up the new payload when next launched. *(The mode file's removal was dropped, 2026-12-15: see
  section 1's Migration.)*
- **Updates:** Sparkle via shipyard. An update replaces the bundle on disk; running apps keep the
  payload they loaded until they relaunch, which is safe because the mode keys and notifications do
  not change between versions (any change to them is a breaking change, handled with a compatibility
  window). *This release's change from the machine-wide file to the keys has none: the maintainer
  ruled, 2026-12-15, that there are no users to carry over yet.*
- **Uninstall:** a documented script (the family's way) that switches every logged-in user to light
  first, then removes everything the package installed.
- **Identity:** short name `darkmode`, pkg identifier `dev.mavergreen.darkmode`, repo
  `Mavergreen/darkmode`; shipyard's `scripts/product-names` gains
  `darkmode dev.mavergreen.darkmode darkmode`, which fixes the updater's feed at
  `https://github.com/Mavergreen/darkmode/releases/latest/download/darkmode.xml`.

### 6. The new repo's history (maintainer, 2026-12-13)

A fresh history, not the grind repo's 331 commits:

- **Left out:** the false starts before the MIP payload: the Flavours theme, the CUIDraw and CGS
  compositor spikes, Nocturne reverse-engineering, the injector daemon (`darkmoded`) and its
  self-contained loader. And every session-notes commit (`notes:`, `NOTES-*.md`).
- **Folded:** each fix commit into the commit it fixes; runs of commits on one fix or one app into
  one commit. The result reads as the product being built, capability by capability: roughly one
  commit per fix module, per stage (proving machinery, menu bar and Dock, switching) and per app or
  batch of apps proven. Builder's call: the exact grouping, aiming at a few dozen commits.
- **Credit:** Wowfunhappy's 96 commits (2026-12-09 to 12-12: Automator, Xcode, the preference-pane
  sweep and more, made by his session on his VM) keep him as author where a curated commit is mostly
  his work, and get a `Co-Authored-By: Wowfunhappy` trailer where his work is folded into a commit
  that is mostly someone else's. Existing `Co-Authored-By` trailers (Claude) carry over to the commit
  they are folded into. Dates: each curated commit keeps the date of the newest commit in it.
- **The tree at the end** is the grind repo's product tree at the import point, minus what does not
  ship (scratch, captures, session notes); the curated history ends exactly there (a diff checks it).
- **Review before push:** the curated repo is built locally; the maintainer reads the log before
  anything is pushed.
- **After the import** (maintainer, 2026-12-13), the grinding moves to the product repo: work happens
  on non-main branches, which may be pushed; before merging, each branch's history is rewritten
  (fixes folded into the commits they fix, false starts dropped) and then fast-forwarded onto
  `main` with the maintainer's OK, as in the grind repo. The grind repo stops taking new work.
- **Docs:** the specs and plans that describe the shipped product go with it (`docs/`); those of the
  false starts stay in the grind repo.
- **License** (maintainer, 2026-12-13): public domain, as Purser and Drydock.
- **Reference artifacts** (maintainer, 2026-12-13): the repo publishes the tools that produce our
  exact Mojave reference artifacts (captures, dumps, catalogues, measured values), never the
  artifacts themselves, in any commit. We regenerate them with those tools when needed and missing;
  anything that reads them says how to regenerate them when they are absent. Decisions kept beside
  them today (an apps reference's `margin`, `ceiling`, `noise`) move into tracked files of their own.

### 7. Building it, in order

0. The product repo, locally, with its curated history (section 6); pushed on the maintainer's go.
1. The switch library and per-user keys (section 1), with the CLI and payload moved over, and the
   `AppleInterfaceStyle` survey. Everything else builds on it.
2. The helper: Auto, location, idle, the menu item, its dictionary.
3. The General pane row.
4. System Events' `dark mode`.
5. The package: shipyard registration (on the maintainer's go), the release workflow, install,
   update and uninstall on the VM.

## Testing (all on the 10.9 VM)

- **The switch library:** the keys written, both notifications posted, the payload switching on each;
  a second user's processes unaffected.
- **The schedule:** with a fixed place and a fast clock, a simulated week switches at each sunset and
  sunrise, waits out activity (idle < 60 s), applies the right mode at login and after wake, and
  survives a time-zone change; no location falls back as specified.
- **The pane row:** opened light and dark, a choice in it switches, a change elsewhere shows in it,
  Apple's controls still work; its look checked against Mojave's capture.
- **The menu item:** each item switches, the check follows changes from elsewhere, the checkbox hides
  and shows it, it is light on the dark bar.
- **AppleScript:** `osascript` sets and gets `dark mode` through System Events (or the fallback), and
  through the helper.
- **The package:** install on a VM with MIP, refused without it, upgrade over the previous version,
  uninstall leaving light and nothing behind; then `make check`, the corpus and the switching run
  with the installed product, not `install.sh`.

## Left to the builder

- The label and layout of the General pane row, after measuring Mojave's pane.
- The icon for the menu item (original artwork, monochrome).
- How the helper is structured internally, and how the payload finds the General pane's views.
- Where 10.9 keeps the Date & Time city's coordinates.
- The exact grouping of the curated history.
