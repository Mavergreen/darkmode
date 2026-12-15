/* platform: macOS-only -- Dark Mode.app */
#import <Cocoa/Cocoa.h>

/* The menu-bar item: a status item, shown while ShowInMenuBar is on (dm_menu_shown), whose menu
   offers Light, Dark and Auto (the current one checked: Auto when it is on), a separator and "Open
   General Preferences…". Light and Dark are hand choices (dm_set_mode: Auto off); Auto turns Auto on
   (dm_set_auto). The checks and the item's presence follow DM_NOTIFY_KEY, read fresh each time, and
   are read again whenever the menu opens; while the menu is open the item is not removed (ShowInMenuBar
   turned off meanwhile removes it once the menu closes, or, should that close never be heard, once the
   run loop is back in its default mode: no menu is tracking then). The icon is a 16 pt template image drawn in code (a circle,
   half filled), so AppKit draws it dark on the light bar and the payload's status-item fix draws it
   light on the dark one. Main thread only. */
@interface DMStatusMenu : NSObject <NSMenuDelegate>
- (NSMenu *)menu;
/* The checks and the status item, from the settings as they are now. */
- (void)refresh;
/* The status item while it is shown, else nil. */
- (NSStatusItem *)statusItem;
@end
