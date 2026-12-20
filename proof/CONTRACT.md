# The proving contract (schema 1)

What Drydock's Dark Mode analysis and darkmode agree on. Defined here, in darkmode; Drydock reads
it the way it reads Recaulk's `providers.json`. This file is the contract's only statement.

Files:
- `proof/fixes.json`: the fix manifest.
- `proof/apps/<bundle-id>.json`: one record per app or helper process.
- `proof/records check <proof-dir> <reference-file>|-`: the gate (`sh proof/check-records.sh <records-tool>`, from the top of a built tree). Without
  the catalogue reference (`-`, or a file not there: `reference/ARTIFACTS.md`), catalogue entries go
  unchecked and it says how to regenerate it.

## Finding kinds, what "the app" is, verdicts

| Kind | Found statically as | Example |
|---|---|---|
| `color.literal` | a send to `NSColor` of a component constructor (`colorWithCalibratedWhite:alpha:`, `colorWithCalibratedRed:green:blue:alpha:`, `colorWithDeviceRed:…`, …) with its constant arguments where recoverable; the CG equivalents (`CGColorCreateGenericRGB`, `CGContextSetRGBFillColor`, …) | Contacts' card background |
| `color.fixed-named` | `+whiteColor`, `+blackColor`, `+lightGrayColor`, … (fixed, not semantic) | a view filling with `+whiteColor` |
| `color.nib` | an archived colour in a nib with components (calibrated/device), not a catalog colour, and the object and key it sits on | a text field's archived white background |
| `draw.custom` | an app (or shipped-framework) class overriding a drawing method (`drawRect:`, `drawWithFrame:inView:`, `drawInteriorWithFrame:inView:`, `drawBackgroundInClipRect:`, `updateLayer`, `drawLayer:inContext:`, …), with the colour findings inside it attached | Calendar's month cells |
| `layer.background` | `setBackgroundColor:` sent to a `CALayer`, with its colour's source | Calendar's grid layers |
| `image.light` | a bundled image that is mostly light and large enough to be a background | a light texture behind a sidebar |
| `web.content` | a `WebView`/`WKWebView` class or subclass in use | Dictionary's entries |
| `ui.non-appkit` | windows made by Carbon (HIToolbox), Java, Qt, Tk | stays light: out of scope |

Semantic colours (`+textColor`, `+controlBackgroundColor`, …) and standard controls are not
findings: the general machinery handles them, and the catalogue proves it.

**What "the app" is, for the analyzer.** The app's bundle, everything shipped inside it (frameworks,
plug-ins), and every system image it loads that is not part of the general machinery. The general
machinery is a declared list of frameworks whose drawing the catalogue covers (AppKit, CoreUI,
QuartzCore, CoreGraphics, Foundation, …). So Calendar's analysis includes CalendarUI and
CalendarDraw, Contacts' includes AddressBook's UI, Finder's includes ImageKit. Leaving one out is a
refusal, as the anti-goals require. A system framework is analysed once per image hash and its
findings are shared by every app that loads it. System Preferences is proven pane by pane: each
`.prefPane` is analysed as part of it, and a pane installed later is unproven until analysed.

**Verdicts** for each finding, in Drydock's style:
- `COVERED` (by fix ID, with the parameters the fix needs for this app);
- `CONFIRMED` (the static half could not settle it, and the driven run did: the view-tree probe ties
  the finding's class to a region on screen, and that region scores within the bar in dark and
  restores exactly in light. This is the "rest by driving the app briefly" the umbrella names. A
  finding whose class never appears on screen in the driven run stays `UNRESOLVED`);
- `EXCEPTED` (a reviewed reason, in the app's record);
- `UNCOVERED` (no fix covers this kind or shape yet: blocks);
- `UNRESOLVED` (the analyzer could not tell, e.g. a colour whose value or receiver it could not
  recover: blocks).

`UNCOVERED` and `UNRESOLVED` block: a record with either cannot be `proven`.

## Roles

A fix that darkens an app's fixed colour maps it to a **semantic role**, named per parameter in the
record (for example: "the record says 'Contacts' card background is a control
background', and the host proves what a control background looks like in dark"). The catalogue's
`role.<name>` entry proves the role on native Dark Mode; a `fix.<name>` entry proves that a fix
draws it.

| Role | Native counterpart (proved on the host) | Palette |
|---|---|---|
| `window-background` | `windowBackgroundColor` | `ds_col_window` |
| `control-background` | `controlBackgroundColor` | `ds_col_text_bg` |
| `text-background` | `textBackgroundColor` | `ds_col_text_bg` |
| `field` | a bezeled text field's background | `ds_col_field` |
| `text` | `textColor` | `ds_col_text` |
| `separator` | `gridColor` | `ds_col_grid` |
| `adaptive` | an `NSTextView` with `usesAdaptiveColorMappingForDarkAppearance` showing that colour | `ds_adaptive_remap` |

## The fix manifest: `proof/fixes.json`

```
{"schema": 1, "fixes": [ FIX, ... ]}
```

FIX:
- `id` (string, unique): `dm.<module>[.<shape>].v<N>`. A changed behaviour is a new version.
- `kinds` (array of finding kinds): what it covers. Empty for a general fix: semantic colours and
  standard controls are not findings.
- `scope`: `"general"` (always on in every listed app), `"app"` (on in an app only when that
  app's record lists it, with its parameters), or `"system"` (on in every process the payload loads
  into, proven or not: the system's own look, as the menu bar, which native Dark Mode darkens
  whatever app is in front). A system fix has no `kinds` and no `params`, and no record lists it.
- `params` (array of key names): the keys each of its rows may carry. `role` takes a role name.
- `catalogue` (array of catalogue entry names): the entries that prove it. Each must be in the
  newest `gates/reference/macos-*.txt`. A fix with no entries covers nothing: a finding `COVERED`
  by it is refused. An entry must drive the fix's own module: the `fix.<role>` entries drive a
  fixed white getter through `dm.appviews.fixed-getter.v1`, so only that fix may cite them.
- `module` (string): the source file that implements it.
- `off` (optional, `true`): the fix is switched off in every process (`fixes.plist`'s `off`), to
  ship its code before it is ready or to take a bad fix out with a rebuilt bundle.

Catalogue entries named `menubar.*`, `statusitems.*` and `dock.*` are the system's own (VM only, ours
only): only a system fix may cite them, and a system fix cites only them.

## The bundle's parameters: `fixes.plist`

`records params` writes `Contents/Resources/fixes.plist`, read by the payload (`ds_params`):

- `<bundle-id>`: that app's record's `fixes`, rows as in the record.
- `off`: the ids of the fixes whose manifest entry says `"off": true`, sorted; absent when none is.
- `proven`: the bundle ids of the proven apps. An app not listed gets the system fixes only. **No
  `proven` key means every app counts as proven** (today's behaviour, until Stage 1's switch writes
  it).
- `unpainted`: the bundle ids of the records that say `"paints": false`, sorted; absent when none
  does. A listed app gets none of the app fixes, proven or not (the system fixes still); the
  appearance answer still, if its record lists `dm.appearance.v1`.
- `off`, `proven` and `unpainted` are reserved: no record may have one as its bundle id.

Who gets what, per process (`ds_params`), decided once at launch:
- **System processes** (SystemUIServer, the Dock, Notification Center): the system fixes only,
  whatever `fixes.plist` or the knob says.
- **The app fixes:** an app that is proven (above) and not `unpainted`.
- **The appearance answer** (`dm.appearance.v1`, Mojave's `effectiveAppearance` and friends): an app
  whose record lists it, unless `off` does. In every other app nothing of it is added, so 10.9's
  classes stay as they are.
- **The knob** (developer only): the current user's `TryUnproven` in `dev.mavergreen.darkmode`
  (`darkmode unproven on|off|status`), read at each app's launch. On, every app counts as proven
  and as if its record listed `dm.appearance.v1`; `unpainted` and `off` still hold. A sandboxed
  app reads its container's copy of the domain, where the key is absent, so the knob does not reach
  it (measured on 10.9.5: TextEdit read no `TryUnproven` while an unsandboxed process read `true`).

## A record: `proof/apps/<bundle-id>.json`

```
{"schema": 1, "bundle_id": ..., "name": ..., "kind": "app"|"helper",
 "proven": {"version": ..., "executable_sha256": ...} | null,
 "analyzer": {"report_sha256": ..., "drydock_version": ...} | null,
 "fixes": {"<fix-id>": [ {"<param>": "<value>", ...}, ... ], ...},
 "findings": [ {"id": ..., "kind": ..., "verdict": ..., "fix": ..., "reason": ...}, ... ],
 "driven": {"scenario": ..., "scores": {...}, "captures_sha256": ...} | null,
 "paints": true|false (optional),
 "verdict": "proven"|"unproven", "date": "YYYY-MM-DD"}
```

- The file's name is its `bundle_id` plus `.json`.
- `fixes`: every app-scope fix this app needs, with at most **`DS_FIX_ROWS` (8)** rows each (the
  payload has that many hooks per fix). A row carries exactly the fix's declared `params`, every
  one, and no two rows of a fix are the same. Where the fix's catalogue proves roles (`fix.<role>`
  entries), a row's `role` must be one of those. Every record's rows go into the bundle, proven or
  not: before the switch to proven-only, every app is dark and needs them. The bundle is built only
  from a tree `records check` passes.
- `proven` needs an `analyzer` with its `report_sha256`, no blocking finding, and a `driven` run
  within the bar. `records allow <proof-dir> <reference> [check's options]` lists the proven
  records, and only from a tree `records check` passes.
- `findings`: the analyzer's, each with its verdict; `fix` for `COVERED`, `reason` for `EXCEPTED`.
- `driven`: `scenario` is the corpus app the run used (`textedit`, `generic-<bundle-id>`); `scores`
  is `{"<state>": {"light_area": v, "low_contrast_text": v, "restore": v, "switch": v, "crash": v}, ...}`,
  held to the apps reference (`gates/README.md`, "The apps reference"): `crash` exactly 0, `restore`
  and `switch` within its noise, the rest within its bar.
- `paints` (optional boolean, default `true`): `false` for an app that darkens itself; it goes into
  `fixes.plist`'s `unpainted`. Such a record lists no app fix but `dm.appearance.v1` (with no rows,
  so the app hears darkmode's mode the way it would hear Mojave's): nothing reads a painting fix's
  rows in an app that paints itself, so `records check` refuses one. Its findings are `EXCEPTED`
  for "the app darkens itself".
- `verdict` may be `proven` only with an `analyzer` report, no blocking finding, and a `driven` run
  within the bar (measured from Mojave: none exists yet, so nothing can be proven).
