#ifndef DS_PARAMS_H
#define DS_PARAMS_H
/* This app's fix parameters (proof/CONTRACT.md): the rows its record gives each
   app-scope fix, read once from the bundle's Resources/fixes.plist (written by
   proof/records params). Pure C over CoreFoundation, GC-neutral. Anything wrong
   with the file (missing, unreadable, malformed, the wrong shape) means no
   parameters, never a failed launch.
   Path: $DM_FIXES_PLIST, else <this image's dir>/../Resources/fixes.plist.
   App: $DM_FIXES_APP, else the main bundle's identifier (none: no parameters). */

#define DS_FIX_ROWS 8   /* the most rows one fix takes in one app; proof/records refuses more */

void ds_params_load(void);   /* idempotent */
unsigned ds_params_rows(const char *fix_id);   /* 0..DS_FIX_ROWS */
/* the row's value for key: a C string valid for the process's life, or NULL */
const char *ds_params_get(const char *fix_id, unsigned row, const char *key);
int ds_params_has(const char *fix_id);   /* 1 if this app's record lists the fix, rows or not */
/* 1 when this app gets the app fixes: no fixes.plist, no top-level `proven`
   array (every app counts as proven until Stage 1's switch writes one), this
   app's id in it, or the knob on (the user's dev.mavergreen.darkmode TryUnproven,
   read once by ds_params_load; a sandboxed app reads its container's copy, where
   the key is absent, so the knob does not reach it). 0: the system fixes only;
   always 0 in a system process. */
int ds_params_proven(void);
/* 0 when the top-level `unpainted` array lists this app (its record says
   "paints": false: it darkens itself), else 1. Unpainted, it gets none of the
   app fixes, proven or not; the answer still, where ds_params_answers says. */
int ds_params_paints(void);
/* 1 when this app gets the appearance answer (dm.appearance.v1, ds_appearance):
   its record lists the fix or the knob is on, the fix is not `off`, and this is
   not a system process. */
int ds_params_answers(void);
/* 1 in SystemUIServer, Notification Center and the Dock: they get the system
   fixes only, whatever fixes.plist says (ds_params_proven is 0 there).
   Notification Center's panel is dark on 10.9 already; the app fixes painted
   its clear panel window dark over the desktop. */
int ds_params_system_process(void);
int ds_params_off(const char *fix_id);   /* 1 if the top-level `off` array lists the fix */

#ifdef DS_PARAMS_TEST
void ds_params_reset(void);   /* forget what was loaded, so a test can load again */
/* read the knob (DM_UNPROVEN_KEY) from this domain instead (NULL: DM_DOMAIN), so a test
   never writes the user's own; kept across ds_params_reset */
void ds_params_knob_domain(const char *domain);
#endif
#endif
