/* platform: macOS-only -- 10.9, an Aqua session */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "ds_toggle.h"
#import "DMStatusMenu.h"

/* Integration test: Dark Mode.app's menu-bar item (helper/DMStatusMenu), built in this process from
   the helper's own sources.
   - items_and_order: Light, Dark, Auto, a separator, "Open General Preferences…".
   - check_follows_elsewhere: `darkmode dark` from a child process: Dark is checked within 2 s.
   - items_switch: Auto's action turns Auto on; Light's sets light with Auto off.
   - checkbox_hides: ShowInMenuBar off: the status item's window leaves the menu bar within 2 s; on:
     back within 2 s.
   - icon_template: the icon is a 16 pt template image (AppKit draws it light on the dark bar).
   Usage: it_helper_menu [path/to/darkmode] (default ./darkmode). Leaves the user's mode, Auto and
   ShowInMenuBar as it found them. Last line: HELPERMENU OK / HELPERMENU FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok)
{
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

/* within(<seconds>, <condition>): the run loop turns until the condition holds or the deadline passes */
static BOOL within(double secs, BOOL (^cond)(void))
{
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:secs];
    while (!cond()) {
        if ([end timeIntervalSinceNow] <= 0) return cond();
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return YES;
}

static NSInteger index_of(NSMenu *m, NSString *title)
{
    return [m indexOfItemWithTitle:title];
}
static BOOL checked(NSMenu *m, NSString *title)
{
    NSMenuItem *i = [m itemWithTitle:title];
    return i && i.state == NSOnState;
}
/* exactly one of Light, Dark, Auto checked, and it is <title> */
static BOOL only_checked(NSMenu *m, NSString *title)
{
    int n = 0;
    for (NSString *t in @[ @"Light", @"Dark", @"Auto" ]) n += checked(m, t);
    return n == 1 && checked(m, title);
}

/* this process's windows on screen at the status-bar level: its status items */
static int status_windows(void)
{
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    int n = 0;
    pid_t me = getpid();
    for (NSDictionary *w in (__bridge NSArray *)list) {
        if ([w[(__bridge NSString *)kCGWindowOwnerPID] intValue] == me
            && [w[(__bridge NSString *)kCGWindowLayer] intValue] == kCGStatusWindowLevel) n++;
    }
    if (list) CFRelease(list);
    return n;
}

/* ShowInMenuBar, as found: absent (NULL) or its value */
static CFPropertyListRef menu_key_copy(void)
{
    CFPreferencesAppSynchronize(CFSTR(DM_DOMAIN));
    return CFPreferencesCopyAppValue(CFSTR(DM_MENU_KEY), CFSTR(DM_DOMAIN));
}
static void menu_key_restore(CFPropertyListRef v)
{
    CFPreferencesSetAppValue(CFSTR(DM_MENU_KEY), v, CFSTR(DM_DOMAIN));
    CFPreferencesAppSynchronize(CFSTR(DM_DOMAIN));
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *dm = argc > 1 ? argv[1] : "./darkmode";
        int saved_dark = dm_mode_is_dark(), saved_auto = dm_auto_is_on();
        CFPropertyListRef saved_menu = menu_key_copy();

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];

        dm_set_mode(0);
        dm_set_menu_shown(1);
        DMStatusMenu *sm = [[DMStatusMenu alloc] init];
        NSMenu *m = [sm menu];

        /* items_and_order */
        NSMutableArray *titles = [NSMutableArray array];
        for (NSMenuItem *i in m.itemArray) [titles addObject:i.isSeparatorItem ? @"-" : i.title];
        NSArray *want = @[ @"Light", @"Dark", @"Auto", @"-", @"Open General Preferences…" ];
        BOOL order = [titles isEqualToArray:want];
        if (!order) printf("  items: %s\n", [[titles componentsJoinedByString:@" | "] UTF8String]);
        expect("items_and_order", order);

        /* check_follows_elsewhere */
        BOOL light_first = within(2, ^{ return only_checked(m, @"Light"); });
        char cmd[1024];
        snprintf(cmd, sizeof cmd, "'%s' dark >/dev/null", dm);
        int st = system(cmd);
        BOOL dark = within(2, ^{ return only_checked(m, @"Dark"); });
        if (!light_first || st != 0 || !dark)
            printf("  light first %d, `darkmode dark` exit %d, Dark checked %d\n", light_first, st, dark);
        expect("check_follows_elsewhere", light_first && st == 0 && dark);

        /* items_switch */
        if (index_of(m, @"Auto") >= 0) [m performActionForItemAtIndex:index_of(m, @"Auto")];
        BOOL autoOn = dm_auto_is_on() == 1;
        BOOL autoChecked = within(2, ^{ return only_checked(m, @"Auto"); });
        if (index_of(m, @"Light") >= 0) [m performActionForItemAtIndex:index_of(m, @"Light")];
        BOOL light = dm_mode_is_dark() == 0 && dm_auto_is_on() == 0;
        BOOL lightChecked = within(2, ^{ return only_checked(m, @"Light"); });
        if (!autoOn || !autoChecked || !light || !lightChecked)
            printf("  Auto on %d (checked %d); then light, Auto off %d (checked %d)\n", autoOn, autoChecked, light, lightChecked);
        expect("items_switch", autoOn && autoChecked && light && lightChecked);

        /* checkbox_hides */
        BOOL shown = within(2, ^{ return (BOOL)(status_windows() == 1); });
        dm_set_menu_shown(0);
        BOOL hidden = within(2, ^{ return (BOOL)(status_windows() == 0); });
        dm_set_menu_shown(1);
        BOOL back = within(2, ^{ return (BOOL)(status_windows() == 1); });
        if (!shown || !hidden || !back) printf("  shown %d, hidden %d, back %d (now %d)\n", shown, hidden, back, status_windows());
        expect("checkbox_hides", shown && hidden && back);

        /* icon_template */
        NSImage *icon = [sm statusItem].image;
        BOOL tmpl = icon && icon.isTemplate && NSEqualSizes(icon.size, NSMakeSize(16, 16));
        if (!tmpl) printf("  icon %p template %d size %s\n", (__bridge void *)icon, icon.isTemplate, NSStringFromSize(icon.size).UTF8String);
        expect("icon_template", tmpl);

        sm = nil;
        dm_set_mode(saved_dark);
        if (saved_auto) dm_set_auto(1);
        menu_key_restore(saved_menu);
        if (saved_menu) CFRelease(saved_menu);
        printf("HELPERMENU %s\n", g_fail ? "FAIL" : "OK");
    }
    return g_fail;
}
