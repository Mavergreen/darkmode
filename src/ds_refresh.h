#ifndef DS_REFRESH_H
#define DS_REFRESH_H
/* The deep refresh, run on every switch in a process with the app fixes
   (the switching design, part 2): every window the app has, every view, the
   layers AppKit made for them, and the caches that hold the other mode's
   drawing, so that each window looks as it would had the app been launched
   in the new mode. Never ends editing, resigns first responder, closes a
   menu or sheet, or scrolls. Main thread. */
void ds_refresh_all(void);
#endif
