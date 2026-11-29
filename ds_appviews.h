#ifndef DS_APPVIEWS_H
#define DS_APPVIEWS_H
/* Apps' own background views that hold a fixed light colour (Contacts'
   ABColoredView, ...): a table of {class, colour getter}. While active, a
   light colour from a listed getter comes back dark (ds_adaptive_remap:
   lightness inverted, hue kept), so drawRect:/updateLayer draw dark. A second
   table lists views whose drawRect: fills with a literal +[NSColor whiteColor]
   (Keychain Access's KeyPreview): +whiteColor answers dark only while one of
   them draws. A third lists views that render text to a cached image from a
   text colour and a background getter (Calendar's CalUIMonthDayView): while
   active those come back light and dark, and ds_appviews_apply() has each
   remake its image. A fourth lists layers that draw their own attributed
   string (Calendar's month title): while one draws and dark is on, its
   getter answers dark runs lightened. A fifth lists cells that draw an
   attributed string held in an ivar (Calendar's "Today"): while one draws
   and dark is on, the ivar holds it lightened, the app's own restored after. Text fields
   inside the listed views draw with their text colour lightened when their
   text layer draws through the cell, and Calendar's smoothed labels smooth
   against a darkened colour. Their non-editable labels paint their
   container's (darkened) layer colour while dark: no box of their own. Classes the process lacks are skipped. ds_appviews_install() is idempotent and
   retries classes that load later; ds_appviews_apply() redisplays them.
   Pure C via the objc runtime (GC-neutral). */
void ds_appviews_install(void);
void ds_appviews_apply(void);
#endif
