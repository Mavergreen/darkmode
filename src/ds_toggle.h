#ifndef DS_TOGGLE_H
#define DS_TOGGLE_H

#define DM_DOMAIN      "dev.mavergreen.darkmode"
#define DM_NOTIFY_KEY  "dev.mavergreen.darkmode.changed"
#define DM_THEME_NOTE  "AppleInterfaceThemeChangedNotification"
#define DM_STYLE_KEY   "AppleInterfaceStyle"                       /* global domain */
#define DM_AUTO_KEY    "AppleInterfaceStyleSwitchesAutomatically"  /* global domain */
#define DM_MENU_KEY    "ShowInMenuBar"   /* DM_DOMAIN, default 1 */
#define DM_PLACE_KEY   "AutoPlace"       /* DM_DOMAIN, string the helper writes, the pane shows */
#define DM_PLACE_NOTE  "dev.mavergreen.darkmode.place"   /* Darwin: the helper wrote DM_PLACE_KEY (only the pane
                                                            listens: no app redraws, the helper re-plans nothing) */
#define DM_UNPROVEN_KEY "TryUnproven"   /* DM_DOMAIN, boolean, default off: every app counts as proven and
                                           answers, as if its record listed dm.appearance.v1 (`unpainted`
                                           and `off` still hold; apps only, never the system processes).
                                           Each app reads it once, at launch. A sandboxed app reads its
                                           container's copy, where the key is absent: the knob does not
                                           reach it (measured on 10.9.5, TextEdit) */
#define DM_COVERAGE_FILE "/Library/Application Support/DarkMode/coverage"

/* The mode is the current user's, in the global preferences, under Apple's keys.
   Every setter synchronizes, then posts both notifications (DM_NOTIFY_KEY, Darwin;
   DM_THEME_NOTE, distributed), and returns 1 if the synchronize failed, 0 if ok;
   dm_set_menu_shown posts DM_NOTIFY_KEY alone (no theme changed). */

/* Synchronizes the global domain, then reads: 1 if dark, 0 if light/absent. */
int  dm_mode_is_dark(void);
int  dm_auto_is_on(void);
int  dm_menu_shown(void);
int  dm_unproven_on(void);
/* By hand: sets the mode AND turns Auto off. */
int  dm_set_mode(int dark);
/* Auto's own switch: sets the mode, Auto stays on. */
int  dm_apply_mode(int dark);
/* The setting only; the helper then applies the mode. */
int  dm_set_auto(int on);
int  dm_set_menu_shown(int on);
/* Writes DM_UNPROVEN_KEY and synchronizes (1 if that failed, 0 if ok); posts nothing: apps read it
   at their next launch. */
int  dm_set_unproven(int on);

#endif
