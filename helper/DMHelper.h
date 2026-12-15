/* platform: macOS-only -- Dark Mode.app */
#import <Cocoa/Cocoa.h>

/* The helper's life: it starts at login (its LaunchAgent), and while Auto is on it switches between
   light and dark at sunset and sunrise (ds_auto_step), through dm_apply_mode only. It re-plans on
   the darkmode notification (Auto turned on: at once), on wake (at once), on a clock or time-zone
   change and on a new location; at launch with Auto on, at once. It writes DM_PLACE_KEY, the note
   that says which place Auto uses. It shows the menu-bar item (DMStatusMenu) while ShowInMenuBar is on.
   Test hook: DM_HELPER_SOURCES=<file> takes the clock and the idle time from that file (the fake
   now in seconds since 1970, then the idle seconds, a line each, re-read on every step; the fake
   clock runs on from each new now; an optional third line "<lat> <lon>" is a location fix, taken as
   Core Location's when it changes), steps at least every second, and logs each decision to stderr. */
@interface DMHelper : NSObject <NSApplicationDelegate>
@end
