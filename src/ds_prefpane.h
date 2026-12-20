/* platform: macOS-only -- the payload, in System Preferences on 10.9 */
#ifndef DS_PREFPANE_H
#define DS_PREFPANE_H
#include <objc/objc.h>

/* The Dark Mode row in System Preferences ▸ General (Appearance.prefPane,
   com.apple.preference.general, principal class LookPref): under 10.9's
   two-item "Appearance:" pop-up, the label "Dark Mode:", the radios Light,
   Dark and Auto, Auto's note ("Switches at sunset and sunrise", then the
   helper's DM_PLACE_KEY text) and the checkbox "Show Dark Mode in menu bar".
   The pane's view grows by the row's height and Apple's controls below the
   pop-up move down as much. Layout: docs/surveys/2026-12-general-pane.md.
   Pure C over the Objective-C runtime, GC-neutral (System Preferences on
   10.9 is garbage-collected). */

/* Called once, in System Preferences: hooks -[LookPref willSelect] (every
   show of the pane, before its window is sized for it), now if the pane's
   bundle is loaded, else when it loads. */
void ds_prefpane_install(void);

/* Adds the row to the pane's main view: 1 when added, 2 when already there
   (either way, that row is the one changes made elsewhere then show in),
   0 when the layout is not the one expected (no main view, its topmost
   pop-up missing or with other than two items, or a view that would move
   down with what is below that pop-up yet begins in its row or above):
   nothing is added or moved, and the first such call in the process logs
   one line. Main thread. */
int ds_prefpane_add_row(id main_view);

/* 1 when the class has -willSelect as 10.9.5's LookPref has it (v16@0:8), the one the row hooks;
   else 0, and the first unexpected layout or pane in the process logs one line (a General pane of
   another build gets no row, and the log says why). */
int ds_prefpane_hookable(Class k);

#endif
