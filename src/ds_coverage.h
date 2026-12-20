#ifndef DS_COVERAGE_H
#define DS_COVERAGE_H
/* Dev-only coverage instrumentation, gated by the presence of DM_COVERAGE_FILE.
   All functions are no-ops unless coverage is active. GC-neutral (pure C runtime
   + fprintf), reference-free. Logs to $TMPDIR/dm-coverage-<pid>.log (the resolved
   path is recorded in the log's header line).

   Order of calls in the payload constructor:
     ds_coverage_init();          // early: open the log if the flag file exists
     ... install normal hooks (ds_textcolor_install, etc.) ...
     ds_coverage_install();       // AFTER ds_textcolor so it wraps our substitutions
   And from dm_activate(): ds_coverage_walk_views();  // snapshot view classes present
*/
void ds_coverage_init(void);
void ds_coverage_open(const char *logpath);   /* coverage on, logging there (init's flag check skipped: tests) */
int  ds_coverage_active(void);
void ds_coverage_install(void);
void ds_coverage_walk_views(void);

/* Logged from the CUIDraw path: widget name + whether we theme it (treated!=0). */
void ds_coverage_cuidraw(const char *widget, int treated);

/* Widget artwork for the fidelity gates' pinned entries: while coverage is
   on, the first time a widget+state is drawn, its untreated CoreUI artwork
   (as 10.9 draws it) is saved as $TMPDIR/dm-widgets/<widget>-<state>.png.
   ds_coverage_wants_art says whether to render it (coverage on and not yet
   saved); ds_coverage_widget_art saves it. */
/* The view-tree probe (gates/vm/viewtree.m), asked for by a distributed
   notification "<DS_VIEWTREE_NOTE>.<pid>": with coverage on, the payload then
   loads DS_VIEWTREE_DYLIB (or $DM_VIEWTREE_DYLIB) and calls its
   viewtree_dump(). In the MIP dir: a sandboxed app can load from there. */
#define DS_VIEWTREE_NOTE  "dev.mavergreen.darkmode.viewtree"
#define DS_VIEWTREE_DYLIB "/usr/share/mip/dmgate-vt-viewtree.dylib"

#include <ApplicationServices/ApplicationServices.h>
int  ds_coverage_wants_art(const char *widget, const char *state);
void ds_coverage_widget_art(const char *widget, const char *state, CGImageRef art);
#endif
