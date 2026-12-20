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

/* What "nothing set" answers from now on: dark (the stand-in) or light (10.9's own). Announces
   nothing. Main thread. */
void ds_appearance_set_dark(int dark);

/* 1 when "nothing set" answers dark (for tests). */
int ds_appearance_is_dark_answer(void);

#endif
