/* platform: macOS-only -- the payload, in apps on 10.9 */
#ifndef DS_APPEARANCE_H
#define DS_APPEARANCE_H

/* Mojave's appearance questions, answered from darkmode's mode (dm.appearance.v1;
   docs/surveys/2026-12-appearance.md). Where 10.9 decides, its two effectiveAppearance
   getters (-[NSView ...], -[NSWindow ...]) end in nil when nothing is set; when dark, they
   answer the stand-in instead: an NSAquaAppearance named NSAppearanceNameDarkAqua, drawn
   as 10.9's own Aqua. An appearance an app set stays what it set; light stays 10.9's own.
   Added: -[NSApplication effectiveAppearance] (replacing one already there),
   -[NSAppearance bestMatchFromAppearancesWithNames:], +[NSAppearance currentDrawingAppearance]
   and -[NSAppearance performAsCurrentDrawingAppearance:]. +currentDrawingAppearance answers
   10.9's +currentAppearance. While a view draws, 10.9 makes that the view's effectiveAppearance,
   asked through the getter, so in drawRect: it answers dark as Mojave does (measured:
   it_appearance's current_drawing_in_drawrect). Outside drawing it is 10.9's default Aqua, dark
   or not (what Mojave answers there is not measured). Pure C over the Objective-C runtime, GC-neutral. */

/* 1 if installed, 0 if inert: 10.9's internals are not what was measured (a class or method
   missing, inherited or of another kind, or the stand-in not the default Aqua), one log line
   says what, and nothing is changed. Idempotent: later calls return the first call's answer.
   Main thread. */
int ds_appearance_install(void);

/* What "nothing set" answers from now on: dark (the stand-in) or light (10.9's own). When
   installed and the answer changes, announces it as Mojave does: for the app, then each window
   ([NSApp windows], ordered in or not) followed by its views depth first, one object at a time,
   KVO will-change and did-change for effectiveAppearance (that object's answer flips between
   the two), and for a view whose answer changed, setNeedsDisplay: and
   viewDidChangeEffectiveAppearance where it has one. Explicit appearances are left as they are
   (10.9's caches are not touched). Views outside the windows' view trees (a tab not shown, a
   view not in a window, one added during the walk) are not told: their answer changes silently
   (what Mojave does there is not measured). A switch asked for during an announcement follows
   it, up to 8 in a row (past that, one log line and it stops). Before install it only records
   the mode. Any thread: from another, the switch happens on the main thread when its run loop
   next turns (in the common modes, so a modal loop does not hold it). */
void ds_appearance_set_dark(int dark);

/* The payload's start: where ds_params_answers() says this app gets the answer, records the
   mode (dark: the app's current one) and installs, so the first frame already answers it;
   elsewhere nothing. Returns ds_appearance_install's answer, or 0. Main thread; after
   ds_params_load. */
int ds_appearance_start(int dark);

/* 1 when "nothing set" answers dark (for tests). */
int ds_appearance_is_dark_answer(void);

#endif
