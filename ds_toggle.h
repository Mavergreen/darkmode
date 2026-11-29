#ifndef DS_TOGGLE_H
#define DS_TOGGLE_H

#define DM_MODE_FILE   "/Library/Application Support/DarkMode/mode"
#define DM_NOTIFY_KEY  "dev.mavergreen.darkmode.changed"
#define DM_COVERAGE_FILE "/Library/Application Support/DarkMode/coverage"

/* Read the mode file. Returns 1 if dark, 0 if light/absent. */
int  dm_mode_is_dark(void);
/* Write the mode file ("dark"/"light") and post the notification. Returns 0 ok. */
int  dm_set_mode(int dark);

#endif
