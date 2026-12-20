# Survey: what Mojave tells an app about its appearance, and where 10.9 decides

Date: 2026-12-20. Machines: the 10.14.6 VM (the oracle) and the 10.9.5 VM with MIP off
(`/usr/share/mip/disabled` present), nothing of ours loaded. Tool: `gates/appearance-probe`.

## The probe

`gates/appearance-probe [--switch]` builds one window with a content view and a subview, a
view set to Dark Aqua inside it (with a subview), and a second window set to Aqua (with a
view). It switches the system to light and prints what each subject answers, then to dark and
prints it again: `<mode> <subject> <question> <answer>`, where the question is `effective`
(the name of `effectiveAppearance`; `nil`; `-` where the receiver has no such method) or
`best:<names>` (`bestMatchFromAppearancesWithNames:`; `nil-receiver` when the effective
appearance is nil; `-` where the method is missing). With `--switch` it then observes every
subject (KVO on `effectiveAppearance`, a view subclass's `viewDidChangeEffectiveAppearance`,
the distributed `AppleInterfaceThemeChangedNotification`) across a switch to dark and back,
printing `event <n> <subject> <kind>` in arrival order. Each switch waits for the theme
notification (at most 5 s), which on 10.14 arrives after AppKit has announced the change.
Whatever happens it puts the mode back as it found it; it exits 2 when a switch during the
probe fails and 3 when putting the mode back fails, saying which on stderr, and prints nothing
then.

It switches 10.14 with SkyLight's `SLSSetAppearanceThemeLegacy` (no Automation consent
needed over ssh) and 10.9 with `darkmode dark|light` (`$DARKMODE`).

On 10.14 it must be built with 10.14's SDK: AppKit gives Dark Aqua only to apps linked
against 10.14 or later, so the 10.9 build run there would measure Aqua.

    regenerate (on the 10.14.6 VM, from a copy of gates/appearance-probe.m):
    /usr/bin/clang -fobjc-arc -framework Cocoa -o appearance-probe appearance-probe.m
    ./appearance-probe --switch > gates/reference/appearance-macos-10.14.6.txt

Three runs gave byte-identical output.

## Mojave's answers (`gates/reference/appearance-macos-10.14.6.txt`)

- Nothing set follows the system: `app`, `window`, `view`, `subview` answer Aqua in light and
  Dark Aqua in dark. The app answers too.
- An explicit appearance holds whatever the system does, and its subtree inherits it:
  `window-aqua` and `view-in-aqua` are Aqua in dark; `view-dark` and `subview-in-dark` are
  Dark Aqua in light.
- `bestMatchFromAppearancesWithNames:` returns an offered name of the receiver's own family
  only: Aqua offered `[Aqua]` gives Aqua, offered `[DarkAqua]` gives nil; Dark Aqua offered
  `[Aqua]` gives nil (no cross-family fallback), `[Aqua, DarkAqua]` gives Dark Aqua.

## Mojave's events on a switch

Each way, in this order (the artifact has the numbers): for every subject that can answer,
one object at a time, KVO will-change then did-change for `effectiveAppearance`: the app,
then each window followed by its views depth first (`window`, `view`, `subview`, `view-dark`,
`subview-in-dark`, then `window-aqua`, `view-in-aqua`). A view whose answer changed gets
`viewDidChangeEffectiveAppearance` right after its own did-change; views whose answer did not
change (`view-dark`, `subview-in-dark`, `view-in-aqua`) get the KVO pair but no callback. The
theme notification arrives last.

What each subject answers while that goes on (`appearance-probe --switch --answers`, which adds
every subject's answer to each event line): an object answers the new appearance from its own
did-change on, and not before. In the app's did-change the app answers the new appearance while
every window and view still answers the old one; in a window's did-change its views still answer
the old one; and so on down the walk. So an observer that reads other objects' answers from inside
its own notification sees only those already told; each object is told in turn.

## 10.9: what it has and what it answers

The programs behind this section and the next are in `docs/surveys/2026-12-appearance/`, each
with its build line at the top; build and run them on the 10.9 VM (MIP off) with the Command
Line Tools' `cc`, no ARC.

    methods                  the appearance methods and their type encodings (below)
    imps                     where they live: offset in AppKit's image, for the disassembly
    appkit-methods > allm.txt  every AppKit method as "<offset> <method>"
    standin-proof            the stand-in proof (below)

`methods` lists `class_copyMethodList` over `NSAppearance`, `NSView`, `NSWindow`,
`NSApplication` (type encodings as the runtime gives them):

- `-[NSView effectiveAppearance]` and `-[NSWindow effectiveAppearance]`, both `@16@0:8`;
  `-appearance`, `-setAppearance:`, `-_kitAppearance`, `-_appearanceBearingParent` on both;
  `-[NSView _recacheEffectiveAppearance]` `v16@0:8`, `-[NSView _viewDidChangeAppearance:]`
  `v24@0:8@16`, `-[NSView _recursiveSendViewDidChangeAppearance:]` `v24@0:8@16`.
- `+[NSAppearance _defaultAppearance]`, `+currentAppearance`, `+setCurrentAppearance:`,
  `+appearanceNamed:`, `+_performWithCurrentAppearance:usingBlock:`; subclasses
  `NSAquaAppearance` and `NSContentAppearance`.
- No `-[NSApplication effectiveAppearance]`, no `-[NSAppearance bestMatchFromAppearancesWithNames:]`,
  no `+currentDrawingAppearance`, no `-performAsCurrentDrawingAppearance:`.

The probe on stock 10.9 (MIP off), light and dark alike: `window`, `view`, `subview` answer
`nil`; `app` cannot answer (`-` to every question); the explicit subjects answer what they were
set to. For `best:`, `window`, `view`, `subview` print `nil-receiver` (there is no appearance to
ask) and the explicit subjects `-` (their appearance has no such method). A darkmode switch
brings this app the theme notification and nothing else.

While a view draws (`cacheDisplayInRect:toBitmapImageRep:`), 10.9 sets `+currentAppearance` to
the view's `effectiveAppearance`, asked through the getter: with darkmode's getters in place
and the mode dark, a view's `drawRect:` sees Dark Aqua in a window with nothing set and Aqua in
a window set to Aqua; light, Aqua (it_appearance's `current_drawing_in_drawrect`, on the 10.9.5
VM). Outside drawing, with the mode dark, `+currentAppearance` is still the default Aqua.

## 10.9: where the answer is decided

From the disassembly of 10.9.5's AppKit (x86_64 slice). The method addresses are
`method_getImplementation` minus the image base, as `imps` and `appkit-methods` print them;
AppKit's symbols are stripped, so the listing is searched by address:

    scp mavericks:/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit AppKit
    lipo -thin x86_64 AppKit -output AppKit64
    otool -tV AppKit64 > AppKit64.s     # then read from a method's address to its ret

- `-[NSWindow effectiveAppearance]` returns `-_kitAppearance`, which is the window's own
  `appearance` (or nil when an internal flag is set). No parent, no default.
- `-[NSView effectiveAppearance]` returns a cached ivar (`_NSViewAuxiliary._cachedEffectiveAppearance`).
  `-_recacheEffectiveAppearance` fills it: the view's own `_kitAppearance`; else, only when it
  has no window or the window has `_hasCustomAppearanceInASubview`, the first non-nil
  `effectiveAppearance` up the superviews; else the window's `_kitAppearance`.
- `+_defaultAppearance` is not on that path. The chain ends in nil: **10.9's fallback is the
  nil that the two `effectiveAppearance` getters return.**

So the place to answer is those two getters: replace their implementation with one that calls
10.9's and, only when it returns nil and darkmode is dark, returns the stand-in. Explicit
appearances never reach the fallback; the views' cache keeps holding what 10.9 put there.

AppKit itself asks `effectiveAppearance` at 43 call sites in 34 methods
(`python3 docs/surveys/2026-12-appearance/callers.py AppKit64.s effectiveAppearance`, the
start addresses looked up in `allm.txt`), most of them drawing
(`-[NSTextFieldCell isOpaque]`, `canSmoothFontsInFrame:forLayerBackedView:`,
`-[NSCell customizedBackgroundTypeForControlView:]`, `-[NSView _drawViewBackingLayer:…]`,
`displayRectIgnoringOpacity:inContext:`, layer updates of scroll, split, tab, table and
toolbar views). They read the answer's `_isDefaultAppearance` (an `NSTextFieldCell` stops being
opaque for any appearance that is not the default, which changes its font smoothing),
`_coreUICatalog` and `_coreUIRenderer`. So the stand-in must be the default appearance in all
but its name:

- `+appearanceNamed:@"NSAppearanceNameDarkAqua"` is no stand-in: on stock 10.9 it returns a
  plain `NSAppearance` with that name, `_isDefaultAppearance` NO, and a catalog and renderer
  that are not Aqua's.
- A runtime subclass of `NSAquaAppearance` (the default's class) whose `-name` returns
  `@"NSAppearanceNameDarkAqua"`, created with `_initWithCoreUIRenderer:<the default's
  _coreUIRenderer> name:@"NSAppearanceNameAqua"`, answers `_isDefaultAppearance` YES and shares
  Aqua's catalog and renderer, in a tool and in an app alike.
  `initWithAppearanceNamed:@"NSAppearanceNameAqua" bundle:nil` would do in a tool, but returns
  nil in every app: it finds Aqua only when the process has no app bundle (measured in
  Stickies and Paseo, and a copy of a tool inside an `.app`).

Proof (`standin-proof`, on the VM): with that stand-in and both getters replaced as above,
dark answered Dark Aqua for a window, its content view, a button in it and a view in no window;
a window set to Aqua and a view in it still answered Aqua; a text field's cell stayed opaque;
a rounded button and a text field rendered (`cacheDisplayInRect:`) byte-identical to their
renders before the hook; back in light the window answered nil again.

## 10.9: how a change is announced

- `-[NSView _viewDidChangeAppearance:(NSAppearance *)a]` stores `a` as the view's cached
  effective appearance, then `invalidateIntrinsicContentSize` and `setNeedsDisplay:YES`.
- `-[NSView _recursiveSendViewDidChangeAppearance:a]` sends `_viewDidChangeAppearance:a` to
  every subview, then recurses into those whose `_kitAppearance` is nil. It overwrites the
  cache of a subview with its own appearance too (it only stops descending there), so it is no
  way to announce a system switch: it would replace explicit appearances. `-setAppearance:`
  on a view or window uses the pair for its own change, with `+setCurrentAppearance:` around it.
- Nothing in 10.9 can send KVO for `effectiveAppearance`: it has no `setEffectiveAppearance:`
  (`methods`), no `+keyPathsForValuesAffectingEffectiveAppearance` (`allm.txt`), and the two
  routines that change the cache write the ivar directly. Nor does it call
  `viewDidChangeEffectiveAppearance` (a 10.14 method; no call site in `AppKit64.s`). The probe
  agrees, for what it watched: on a switch it saw only the theme notification. Announcing a
  switch the way Mojave does means sending both ourselves, and `setNeedsDisplay:YES` for the
  redraw.

## An app that follows the system: Mavericks Paseo

Paseo 0.21.5-mavericks.1 (`dev.mavergreen.paseo`, not sandboxed) on AquaWebKit's WKWebView,
its appearance set to System (the default), on the 10.9.5 VM with darkmode's package and MIP on:

- With its record (`dm.appearance.v1`, `"paints": false`): `darkmode dark` turns its whole
  window dark at once, in Paseo's own dark palette, and `darkmode light` turns it back. Launched
  while dark, the first frame of its window caught (screenshots every 1.5 s) was already dark;
  a light frame shorter than that cannot be ruled out.
- With no record and the knob off: after `darkmode dark` it stays light while the menu bar and
  the Dock go dark (no appearance answer is installed there). Paseo's window is all web
  content, so darkmode's painting leaves nothing visibly changed.
- With no record and the knob on (`darkmode unproven on`, Paseo relaunched): launched light, it
  went dark on `darkmode dark` (the way back to light was not captured), and darkmode paints it
  as well. That changes nothing that shows: below the menu bar the dark screenshots, record and
  knob, are pixel for pixel the same, since everything in Paseo's window is web content, which
  darkmode does not paint. The record's `"paints": false` keeps the painting out all the same:
  there is nothing in Paseo for it to do.
