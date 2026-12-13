# Prior art

> Each entry says what was read or measured, and when. "Not measured here"
> marks a claim that comes only from the source's own code, not from a test
> on a 10.9 install.

## Mavernix: a dark look taken from ProKit

<https://github.com/Mavernix/mavernix>

Mavernix takes artwork from a Mavericks install image and uses it to theme a
Linux desktop so it looks like 10.9. Its "Sea Lion Dark" theme comes from
Apple's own 2013 dark artwork. The author's video
(<https://www.youtube.com/watch?v=GfNLKH6XH6M>) credits this to Final Cut
Pro, which "shipped a secret dark theme to Mavericks."

Read on 2026-11-17 at commit `7a2055a`. The code says the artwork comes from
the **base OS**, not from Final Cut Pro:

- `src/apps/theme-installer/backend/looks/sea-lion/needed-files.txt:222`
  lists
  `System/Library/PrivateFrameworks/ProKit.framework/Versions/A/Resources/ProThemeBits.car`
  as a file in **`Essentials.pkg`**, with SHA-256
  `1be438fd…a9b788`. Measured 2026-11-17 on 10.9.5 (
  13F1911): the file is present (100255514 bytes, dated Aug 25 2013),
  `shasum -a 256` matches exactly, and `pkgutil --file-info` reports
  `pkgid: com.apple.pkg.Essentials`, `pkg-version: 10.9.0.1.1.1306847324`.
  The dark artwork ships with the base OS. Final Cut Pro does not need to
  be installed.
- `carfile.py` decodes that `.car` file: a BOMStore holding the RENDITIONS,
  COLORS and gradient trees, with per-row RLE pixels in "MLEP" payloads. It
  writes PNGs for each "look", plus `colors.json` and `gradients.json`.
- `make_dark_theme.py` uses look **5** (`DARK_LOOK = 5`), the Pro apps' dark
  look. It reads named colours (`controlBackgroundColor`, `menubarTextColor`,
  `menubarSelectedTextColor`, …), gradients
  (`TitleBar_WindowBackgroundGradient`), and control pictures (push buttons,
  check boxes, segmented controls, the progress bar, `MenuBar.psd`,
  `TitleBar_RG_WindowControl`).
- Its own notes list gaps in look 5: there is no Dock artwork; some pictures
  exist only at single density; the default button does not change when
  pressed; and `menubarTextColor` is too dim for a whole menu bar.

**Not measured here:** whether `ProKit.framework` loads into an ordinary
app, and whether its look 5 contents match what `carfile.py` decodes.

### Why it matters to us

The darkmode engine currently picks its colours by hand (`ds_palette.h`) and
compares them against modern macOS (`ds_reference`, from a Tahoe capture).
ProKit's look 5 is a **period-correct** dark palette and artwork set, made by
Apple for 10.9-era controls. We could use it in two ways:

1. As a colour source: compare `colors.json`'s look 5 against
   `ds_palette.h`.
2. As a rendering path: ProKit itself might draw dark controls in-process.
   This needs a test on 10.9.5 before any design depends on it.

## MIP for Mavericks: injection at app check-in

<https://github.com/Wowfunhappy/MIP>, a fork of
<https://github.com/LIJI32/MIP> (MIT).

Read on 2026-11-24 at commit `bd7a1ca`. The Mavericks port is
`67f0787` (2026-11-22). Five follow-up commits on 11-23 and 11-24 rework
setuid handling and when injection happens. The fork has no releases.

How it works, from the source:

- A root LaunchDaemon (`local.lsdinjector`) runs `/usr/local/bin/inject`,
  which loads `lsdinjector.dylib` into `launchservicesd`. On 10.9,
  launchservicesd runs as root with no sandbox, so it takes task ports
  itself (`injector/direct_inject.c`). There is no separate injectd.
- `lsdinjector` hooks the `_LSApplicationCheckIn` handler. A process that
  checks in is blocked waiting for the reply, and `loader.dylib` is
  injected into **the thread that is checking in** before the reply goes
  out. In an app, that thread is the main thread, inside
  `-[NSApplication init]`, so the loader runs before the main menu, the
  delegate or any window exists (`loader/loader.m`).
- View services (XPC services with an NSApplication, such as the
  sandboxed open/save panel) check in from a background queue. The loader
  hooks `-[NSApplication init]` and loads bundles there, on the main
  thread.
- At boot, it catches up apps that checked in before launchservicesd was
  hooked. If MIP is installed into a running session, apps that are
  already running are left alone (`injector/inject.c`).
- setuid/setgid processes are skipped. `/usr/share/mip/disabled` is a
  kill switch.
- Bundles go in `/usr/share/mip/Bundles`. A MIP bundle is chosen by the
  `MIPBundleNames` / `MIPExecutableNames` / `MIPExcludedBundleNames` /
  `MIPUseBlacklistMode` keys. A bundle with only SIMBL keys is treated as
  a SIMBL plugin and loaded after `NSApplicationDidFinishLaunching`,
  unless it sets `MIPLoadEarly`.
- Build: `make pkg` with Command Line Tools 6.2 on 10.9.5 needs
  `SYSROOT=/`, because with CLT only, `xcrun --show-sdk-path` is empty and
  the empty `-isysroot` swallows the next flag. Python 2.7 is enough
  (`tools/payload2bin.py`). Signing is optional. Measured 2026-11-24 on
  the 10.9.5 VM: the build succeeds and produces `build/MIP.pkg`.

### Trial on the 10.9.5 VM (2026-11-24)

Our current `darkmode.dylib`, unchanged, was packaged as a MIP bundle:
`Contents/MacOS/darkmode` is the dylib, and `Info.plist` has
`MIPBundleNames` = TextEdit, System Preferences, Finder and
`MIPSupportsGC` = true. NSBundle loads an `MH_DYLIB` executable without
complaint. `darkmoded` was unloaded for the trial, so only one delivery
path was live. MIP was installed into the running session with the
fork's `.pkg`.

**First frames, TextEdit, warm launches.** Screenshot every ~0.3 s from
`open`, with the brightness of the document area measured per frame:

| delivery | launches | white document frame before dark | window first seen |
|---|---|---|---|
| `darkmoded` (poll + `mach_inject`) | 5 | 3 of 5 | 3.9–4.5 s |
| MIP | 6 | 1 of 6 | 2.2–2.8 s |

The first `darkmoded` launch after boot (cold) stayed light for more than
6 s. In the one MIP flash, the toolbar was already dark and only the text
view was white. That points at our payload, not at MIP: `darkspike_init`
defers `dm_activate()` with `dispatch_async` to the main queue, and a
window can draw before that block runs. Under MIP's load point, activating
synchronously in the constructor may close this gap. Untested.

Windows also appeared sooner under MIP. Probably no injector was
competing for the CPU, but this was not isolated.

**Coverage:**

- The payload's `NSApp` gate passed at MIP's load point. Our hooks
  activated in TextEdit, System Preferences and Finder.
- **Sandboxed open panel (view service):** MIP loaded the bundle into
  `com.apple.appkit.xpc.openAndSavePanelService`, which matched on its
  client's bundle ID, and the panel drew dark.
- **System Preferences:** loaded and dark. Each pane host
  (`*.remoteservice`: users, security, datetime) also got the bundle and
  drew dark. The GC worry from the static check
  (`loader.dylib`'s imageinfo flags are 0, and System Preferences' are
  `0x02`, "supports GC") did not happen: the loader loads and runs there.
- **Boot:** with MIP enabled and `darkmoded` disabled, login was normal.
  MIP's boot catch-up injected Finder (and two other early pids), and
  Finder had our bundle.
- MIP's `loader.dylib` goes into **every** GUI process that checks in,
  including loginwindow, Dock, SystemUIServer, NotificationCenter,
  UserEventAgent and iTerm2. Our payload loaded only where the bundle's
  filter allowed. Our `block:` list would become `MIPExcludedBundleNames`
  (it matches any loaded bundle, main bundle included), and going global
  would mean `MIPUseBlacklistMode`. Either way, MIP's own loader still
  sits in loginwindow.
- Not caused by MIP: the Dock shows one System Preferences icon per
  live pane host. Native 10.9 does the same with MIP's kill switch on and
  nothing injected.
- No crashes, hangs or new crash reports during the trial. Removal is
  clean: delete the plist, `/usr/share/mip`, `inject`, the header and
  the pkg receipt, then reboot so launchservicesd drops the hook.

### Update, 2026-11-26

- MIP `3b85e0e` (2026-11-25), "Load into garbage-collected apps again":
  in an app that runs with GC (Chronicle is the example), the Obj-C
  runtime refused the unmarked loader, and with it every bundle. So the
  static worry above was real, but System Preferences did not hit it in
  our trial. The fork now marks the loader with Apple's `markgc`. Our
  payload is pure C with no `__objc_imageinfo`, and our bundle sets
  `MIPSupportsGC`, so it should load wherever the loader does. **Not
  measured here** in a GC-required app.
- <https://github.com/Wowfunhappy/MIP-Plugins> (created 2026-11-23): the
  author's SIMBL plugins ported to MIP. As of `061fa0b` they are
  ArchiveUtilityPlus, ColorfulSidebar, Goodbye, GreenFullscreen,
  KeynoteScrollPresentation, SnowLeopardScrollBars and SnowLeopardWindows,
  plus ZKSwizzle. Several redraw the same chrome we redraw (window frames,
  scroll bars, sidebar icons). **Not measured here:** how they get along
  with our CUIDraw and NSColor hooks in the same process.
- Decision (2026-11-26): MIP is our planned delivery path. We build and
  test against a pinned MIP commit now. Shipping waits for its first
  release, which the author plans once he has used it for longer.
  Anything we need from MIP we contribute upstream.

### Second trial (2026-11-26, MIP `3b85e0e`)

- **Early activation, measured in-process** (`it_earlyload`: payload
  loaded right after `-[NSApplication init]`, mode dark, no run-loop turn
  yet). Before the fix: inactive, first-frame text view page luminance
  1.000. After: active, 0.157. Screenshot timing of TextEdit under MIP
  then showed no white frame in 14 launches, but the host was heavily
  loaded and frames came seconds apart, so that is not evidence on its
  own.
- **GC-required app:** a minimal app with its executable marked
  GC-required (`__objc_imageinfo` flags `0x06`) ran with GC on, MIP
  loaded our bundle there, and its text view drew dark.
- **Beside Wowfunhappy's plugins** (MIP-Plugins `061fa0b`, built with its
  pinned clang 3.4): ColorfulSidebar and GreenFullscreen loaded into
  Finder and TextEdit beside our bundle, with no crashes. ColorfulSidebar's
  colour icons draw on our dark sidebar. SnowLeopardWindows and
  SnowLeopardScrollBars were not tested: they need a 10.6 install DVD.
- **Bundle built from `targets.conf`** by `mipbundle.sh`
  (`make DarkMode.bundle`): `block:` entries become
  `MIPExcludedBundleNames`, `allow:` entries `MIPBundleNames`; with no
  `allow:` entries the bundle uses `MIPUseBlacklistMode`.

### What it means for us

- MIP fixes the delivery problems that are due to polling: earlier load,
  no missed short-lived processes, view services covered, and caught up
  at boot. It reached every target `darkmoded` reaches.
- The leftover first-frame flash is in our payload (deferred activation).
  It needs a fix whichever delivery path we use.
- Footprint: a hook inside launchservicesd, and a loader in every GUI
  process, loginwindow included. `darkmoded` touches only what
  `targets.conf` allows. On a machine already running MIP for other
  plugins, that footprint is already there.
- Only one delivery path may be live at a time. A MIP bundle and
  `darkmoded` loading the same dylib from two paths would install every
  hook twice.
