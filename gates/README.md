# Fidelity gates

Tooling that turns finding dark-mode gaps into checks that ratchet. Two
gates:

- **The class gate** (`it_catalogue`, in `make check` on the VM): every class
  of object found wrong in dark is a catalogue entry in `catalogue.m`, drawn
  headless under the payload, light → dark → light, with rules about its
  parts. Red while the class is wrong, green once it does what native Dark
  Mode does, and light must come back byte for byte.
- **The corpus gate** (`corpus.sh`, run from the host in our VM turn): real
  apps in known-challenging states, every window captured light, dark and
  light again, scored for faults, and held to a baseline that only goes down.

Native Dark Mode on the host is the oracle: rules are proved there
(`reference.sh`), never copied by hand.

## The loop

1. Run the corpus (or one app); read the per-window faults and the captures.
   `WIDGET <name>` lines name CoreUI widgets the apps drew that the
   catalogue does not cover yet: candidates.
2. For a fault, identify its class of object (probe, view tree, coverage log), add a
   catalogue entry: it is red.
3. Fix; the entry goes green; `make check` stays green.
4. Re-run the corpus for the apps the fix touches (or all, for invasive
   fixes); `--accept` the improvement; commit entry, fix and baseline
   together.

## Commands

| Where | Command | What |
|---|---|---|
| VM | `make check` | the whole suite, `it_catalogue` among it (`CATALOGUE OK`) |
| VM | `sh it_statusitems.sh` (in a built tree, our MIP turn) | dm.statusitems.v1 in the real SystemUIServer and Notification Center: every status item light in dark, stock in light, no crash (`ITSTATUSITEMS-SUI OK`); not in `make check`, it takes MIP |
| VM | `sh it_dock.sh` (in a built tree, our MIP turn) | dm.dock.v1 in the real Dock: the shelf dark in dark and stock in light across switches without a restart, on the left too, the running lights showing, Launchpad its own, no crash (`ITDOCK OK`); not in `make check`, it takes MIP |
| VM | `IT_DUMP=/tmp/x ./it_catalogue` | also writes each entry's light and dark renders and a contact sheet |
| host | `sh gates/reference.sh` | proves every rule on native DarkAqua; writes `reference/macos-<ver>.txt` and a contact sheet |
| host | `make gates-check` | fails when a gate source (`catalogue.m`, the harness, the rule language) changed since the reference was written |
| host | `make gates-host-test` | tests for `analyze`, `ratchet.sh` and `corpus.sh` |
| host | `sh gates/corpus.sh --all` or `<app>...` | runs the corpus on the VM, scores it, checks the baseline |
| host | `sh gates/corpus.sh --accept --all` | lowers the baseline to a better run |
| host | `sh gates/corpus.sh --accept-worse <app> "<reason>" <app>` | raises one app's baseline, recording why |
| host | `sh gates/corpus.sh --dry-run <app>` | the AppleScript and shell each step will send; no VM |
| host | `sh gates/corpus.sh --report <results-dir>` | the host half again on an earlier run |
| host | `sh gates/corpus.sh --generic <bundle-id>` | an app with no corpus file, as `generic-<bundle-id>`: `corpus/generic.corpus.in`'s launch, new (⌘N), prefs (⌘,) and open-panel (⌘O) states; a window it guessed at and missed is reported, not failed |
| host | `gates/analyze --mark <key>.dark.png out.png` | the capture with its faults marked: low-contrast text tiles outlined red, light pixels tinted yellow |
| host | `gates/analyze --probe <png> <x> <y>` | one pixel's luminance as the scores read it (raw samples, no colour matching) |
| host | `sh gates/corpus.sh --probe <app>` | a run that also takes each state's view tree while dark: `<out>/<app>/<state>/viewtree.txt` (`gates/vm/viewtree.m`: class, screen rect in winlist's points, layer, `-backgroundColor`, text colours, unowned sublayers, layer contents, who draws; each app class's colour/layer/draw methods and ivars): which object paints a fault |

The view tree comes from `gates/vm/probe.sh`, with no debugger: with
coverage on, the payload listens for a notification addressed to its pid
(`gates/vm/viewtree-post <pid>`), then loads the probe from
`/usr/share/mip/dmgate-vt-viewtree.dylib` (a sandboxed app such as Calendar
can load from there, not from `/tmp`) and calls its `viewtree_dump()`. The
script builds and installs that dylib, asks (again, if a busy app missed
it), and removes it; the run's cleanup removes it too. (Injecting with lldb
crashed Finder when dark: not for corpus runs.)

Builds on the host need Apple's clang: the `clang` on `PATH` may be the
10.9 cross compiler (`make CC=/usr/bin/clang ARCH= <target>`; the host
targets above already do this).

## The catalogue

An entry is a name, a build block (the control, as this OS sizes it; `nil`
when the class is absent here, which is a `SKIP`), up to eight probes and
up to eight rules.

A probe is a point or a rect placed by fractions of the control's bounds
plus offsets in points (`AT(name, fx, fy, dx, dy)`,
`RECT(name, measure, fx, fy, dx, dy, fw, fh, dw, dh)`), measured on the
dark render: the luminance at the point (`GATE_AT`), or the mean, darkest
or brightest in the rect. `surface` is always defined: the backdrop the control sits on.

Rules:

```
rule := expr ~ expr +- NUM  |  expr > expr  |  expr < expr     (~: within NUM)
expr := term {(+|-) NUM}
term := NAME | NUM | over(term, NUM)    over(t, a) = t + a(1 - t): white at alpha a over t
```

e.g. `face ~ over(surface, 0.07) +- 0.05` — the face is 7% white over its
backdrop, as native's is.

A rule native breaks is a wrong rule: fix its probe. Where we keep 10.9 on
purpose (its bezel shapes), mark the rule **ours only** with the reason; the
host skips it and lists it. Never widen a tolerance to make native pass.

**Pinned entries** are widgets only a real app draws (TextEdit's textured
format-bar controls): their CoreUI artwork, recorded on 10.9 with coverage
on (`$TMPDIR/dm-widgets`, then `widgets/`), is replayed through the
payload's CUIDraw replacement. Their rules are ours only, with relations
taken from the native entry named in `native_from`.

The `/* widgets: ... */` comment in `catalogue.m` lists the CoreUI widgets
the entries cover; add a new entry's widget there.

## The corpus

`corpus/<app>.corpus`, one per app:

```
app <bundle-id>
fixture <name>                 # corpus/fixtures/<name>.{setup,teardown}.sh
state <name>
  open <path>                  # first step: the app launches with it
  key cmd+shift+s              # cmd, shift, opt, ctrl; return, escape, tab...
  menu Format > Font > Show Fonts
  osa <applescript>
  sh <shell line>
  wait <seconds>
```

Each state: light, the app launched fresh, the steps, then every window
(layers 0-20, so floating and modal panels too) captured by id. After each
switch, windows are captured again every second until none changes (up to
10 s): apps redraw at their own pace. A sheet is not scored on its own:
`screencapture -l` grabs its whole parent, which is scored already. Faults per
window (`analyze`):

- `light_area`: share of the dark capture that is light surface: luminance
  above 0.75 and part of a patch at least 5 pixels across (a morphological
  opening), so light text, and light lines thinner than that (Calendar's
  hour lines), do not count;
- `low_contrast_text`: share of text-like 12px tiles whose strongest ink is
  within 0.35 of their background (text-like: ink spread over rows and
  columns, switching with the background often, so control edges and
  separators don't count; see `analyze.m`);
- `restore`: share of pixels that differ between the first and last light
  captures (a score, not a hard check: live windows are never identical);
- `crash`: a crash report of the app since the state began.

`corpus/allow.txt` lists regions meant to stay light (photos, swatches),
`<app> <state> <key> <x> <y> <w> <h> <reason>` in window points. Keep it
small; every line has a reason.

`corpus/baseline.txt` holds the last accepted scores. A run fails when any
window is worse by more than the noise (`RATCHET_NOISE`, default 0.006: live
content moves scores about that much from run to run), a crash appears, or a
known window is missing; new windows are reported, not failed, and so is each
fault better by more than the noise (`BETTER`): the run's whole delta.

Fixtures make test data named `dmgate-` and delete exactly that, also after
a failed or cut-off run (every teardown runs again before the next run).
The crasher refuses to start while another alert is showing, since its
teardown dismisses the dialog by killing UserNotificationCenter.

The `pim` fixture (Contacts cards, a Calendar with events) can't script
Contacts or Calendar: 10.9's privacy check (TCC) attributes anything started
under ssh to the ssh session's root process and refuses it. So it builds
`dmgate-PIM.app`, ad-hoc signed as `dev.mavergreen.dmgate-PIM`, and launches
it with `open`, which makes the app its own responsible process. The app has
a standing Contacts and Calendar grant in the user's TCC database (approved
by the maintainer, 2026-11-28), matched to that identifier, so any build
satisfies it; the fixture refreshes the grant each time it runs. The data
leaves with the teardown; the grant stays.

### The apps reference: the driven bar

A record may say `proven` only if its driven run is within the bar (`proof/CONTRACT.md`). The bar
is Mojave's own Dark Mode, measured on the same corpus states: `gates/reference/apps-macos-<ver>.txt`,
written on a Mojave box by `corpus.sh --native` (the Mojave plan; none exists yet, so nothing can be
proven). `records check --apps-reference <file>` holds every proven record to it.

```
# comment lines start with #
margin 0.02
ceiling light_area=0.05 low_contrast_text=0.10
<corpus-app> <state> light_area=<v> low_contrast_text=<v>
```

- A proven record's `driven.scenario` names the corpus app (`textedit`, or `generic-<bundle-id>`)
  and must drive this record's own app: a corpus file's `app` line (so the check needs
  `--expect-apps <corpus-dir>`), or the id after `generic-`.
- Each of its `driven.scores` states must be no greater than Mojave's score for that app and state
  plus the margin, in each of `light_area` and `low_contrast_text`, or no greater than the ceiling
  where Mojave has no score for that state. Every state Mojave scored for the scenario must be
  there: a record can't pass by leaving the hard ones out.
- `crash` and `restore` must be 0 in every state.
- With no apps reference, a proven record fails: "proven, but there is no apps reference to hold it
  to (needs Mojave)". A reference without a margin or ceiling line is refused.

### What the corpus does not cover yet

- **Finder's "reopen windows" alert**: it appears when Finder crashed while
  reopening windows; killing Finder (even with SIGABRT) relaunches it
  quietly, so there is no deterministic route to the alert. Dropped.
- **Mail**: with no account on the VM, Mail shows its account setup and its
  AppleScript times out, so the state is "what Mail shows at launch".

## The VM

The VM is shared and coordinated. `corpus.sh` needs our turn: MIP
installed and switched on (no `/usr/share/mip/disabled`); otherwise it exits
3 and touches nothing. Tests (`make check`) need MIP switched *off*. It works
under `/tmp/dmgate` on the VM's local disk, writes nothing to NFS, and
leaves the VM light with no `/tmp/dmgate` and no coverage flag. UI scripting
(assistive access) is on, once, for the ssh client.

When handing the VM back: switch file present, mode light, the committed
bundle installed, nothing of ours running or left in `/tmp`, console user
logged in.
