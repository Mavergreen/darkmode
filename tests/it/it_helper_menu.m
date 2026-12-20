/* platform: macOS-only -- 10.9, an Aqua session */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <signal.h>
#include <string.h>
#include <notify.h>
#include "ds_toggle.h"
#import "DMStatusMenu.h"

/* Integration test: Dark Mode.app's menu-bar item (helper/DMStatusMenu), built in this process from
   the helper's own sources.
   - items_and_order: Light, Dark, Auto, a separator, "Open General Preferences…".
   - check_follows_elsewhere: `darkmode dark` from a child process: Dark is checked within 2 s.
   - items_switch: Auto's action turns Auto on; Light's sets light with Auto off; each check moves
     when the notification comes back, not in the action.
   - checkbox_hides: ShowInMenuBar off: the status item's window leaves the menu bar within 2 s; on:
     back within 2 s.
   - hide_waits_for_menu: ShowInMenuBar off while the item's menu is open: the item stays until the
     menu closes, then goes.
   - icon_template: the icon is a 16 pt template image (AppKit draws it light on the dark bar).
   - open_general: "Open General Preferences…" opens System Preferences on General (SKIP when System
     Preferences is already running: that instance is the user's).
   Usage: it_helper_menu [path/to/darkmode] (default ./darkmode). Leaves the user's mode, Auto and
   ShowInMenuBar as it found them, on any exit but SIGKILL. Env: IT_RAISE="<case> <signal number>"
   raises that signal after the case (to show the restore). Last line: HELPERMENU OK / HELPERMENU FAIL. */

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

/* The user's settings as found, put back on every way out: the end of main, exit(), and the signals a
   run can die of (interrupted, killed politely, or crashed). Best effort in a crash: preferences are
   not async-signal-safe, but a stuck restore is no worse than none. Only SIGKILL escapes it. */
static int g_saved_dark, g_saved_auto;
static CFPropertyListRef g_saved_menu;
static volatile sig_atomic_t g_saved, g_restored;
static void restore_settings(void)
{
    if (!g_saved || g_restored) return;
    g_restored = 1;
    dm_set_mode(g_saved_dark);
    if (g_saved_auto) dm_set_auto(1);
    CFPreferencesSetAppValue(CFSTR(DM_MENU_KEY), g_saved_menu, CFSTR(DM_DOMAIN));
    CFPreferencesAppSynchronize(CFSTR(DM_DOMAIN));
    notify_post(DM_NOTIFY_KEY);
}
static void on_signal(int sig)
{
    alarm(5);   /* a restore stuck on a lock the crash left held: SIGALRM ends the run instead */
    restore_settings();
    signal(sig, SIG_DFL);
    raise(sig);
}
static void save_settings(void)
{
    g_saved_dark = dm_mode_is_dark();
    g_saved_auto = dm_auto_is_on();
    CFPreferencesAppSynchronize(CFSTR(DM_DOMAIN));
    g_saved_menu = CFPreferencesCopyAppValue(CFSTR(DM_MENU_KEY), CFSTR(DM_DOMAIN));
    g_saved = 1;
    atexit(restore_settings);
    int sigs[] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP };
    for (size_t k = 0; k < sizeof sigs / sizeof sigs[0]; k++) signal(sigs[k], on_signal);
}
/* IT_RAISE="<case> <signal number>": raise that signal once the case is done (to show the restore) */
static void maybe_raise(const char *name)
{
    const char *r = getenv("IT_RAISE");
    char c[64];
    int sig;
    if (r && sscanf(r, "%63s %d", c, &sig) == 2 && !strcmp(c, name)) raise(sig);
}

/* System Preferences' running instances */
static NSArray *sysprefs(void)
{
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.systempreferences"];
}
/* the frontmost pane's id, asked only of a running System Preferences (tell would launch one), at most 5 s */
static NSString *current_pane(void)
{
    if (!sysprefs().count) return nil;
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = @"/usr/bin/osascript";
    t.arguments = @[ @"-e", @"tell application \"System Preferences\" to id of current pane" ];
    NSPipe *out = [NSPipe pipe];
    t.standardOutput = out;
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    [t launch];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
    while (t.isRunning && [end timeIntervalSinceNow] > 0) usleep(50000);
    if (t.isRunning) {
        [t terminate];
        [t waitUntilExit];
        return nil;
    }
    NSData *d = [[out fileHandleForReading] readDataToEndOfFile];   /* osascript has exited: EOF */
    return [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *dm = argc > 1 ? argv[1] : "./darkmode";
        save_settings();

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
        maybe_raise("items_and_order");

        /* check_follows_elsewhere */
        BOOL light_first = within(2, ^{ return only_checked(m, @"Light"); });
        char cmd[1024];
        snprintf(cmd, sizeof cmd, "'%s' dark >/dev/null", dm);
        int st = system(cmd);
        BOOL dark = within(2, ^{ return only_checked(m, @"Dark"); });
        if (!light_first || st != 0 || !dark)
            printf("  light first %d, `darkmode dark` exit %d, Dark checked %d\n", light_first, st, dark);
        expect("check_follows_elsewhere", light_first && st == 0 && dark);
        maybe_raise("check_follows_elsewhere");

        /* items_switch: each action's setting, read fresh at once; its check only once the notification
           has come back (still the old check before the run loop turns: the action does not set it) */
        BOOL autoOn = NO, autoStale = NO, autoChecked = NO, light = NO, lightStale = NO, lightChecked = NO;
        /* the item's own action, sent as a click sends it (performActionForItemAtIndex: would update
           the menu first, through its delegate) */
        void (^click)(NSString *) = ^(NSString *title) {
            NSMenuItem *i = [m itemWithTitle:title];
            [NSApp sendAction:i.action to:i.target from:i];
        };
        if (index_of(m, @"Auto") >= 0) {
            click(@"Auto");
            autoOn = dm_auto_is_on() == 1;
            autoStale = only_checked(m, @"Dark");
            autoChecked = within(2, ^{ return only_checked(m, @"Auto"); });
        }
        if (index_of(m, @"Light") >= 0) {
            click(@"Light");
            light = dm_mode_is_dark() == 0 && dm_auto_is_on() == 0;
            lightStale = only_checked(m, @"Auto");
            lightChecked = within(2, ^{ return only_checked(m, @"Light"); });
        }
        BOOL sw = autoOn && autoStale && autoChecked && light && lightStale && lightChecked;
        if (!sw) printf("  Auto: on %d, check not yet moved %d, checked %d; Light: light with Auto off %d, check not yet moved %d, checked %d\n",
                        autoOn, autoStale, autoChecked, light, lightStale, lightChecked);
        expect("items_switch", sw);
        maybe_raise("items_switch");

        /* checkbox_hides */
        BOOL shown = within(2, ^{ return (BOOL)(status_windows() == 1); });
        dm_set_menu_shown(0);
        BOOL hidden = within(2, ^{ return (BOOL)(status_windows() == 0); });
        dm_set_menu_shown(1);
        BOOL back = within(2, ^{ return (BOOL)(status_windows() == 1); });
        if (!shown || !hidden || !back) printf("  shown %d, hidden %d, back %d (now %d)\n", shown, hidden, back, status_windows());
        expect("checkbox_hides", shown && hidden && back);

        /* hide_waits_for_menu: the checkbox turned off while the item's menu is open (and as it opens:
           menuNeedsUpdate) leaves the item in place until the menu closes, then removes it */
        [sm menuWillOpen:m];
        [sm menuNeedsUpdate:m];
        dm_set_menu_shown(0);
        [sm menuNeedsUpdate:m];
        BOOL stays = within(0.5, ^{ return (BOOL)(status_windows() != 1); }) == NO;
        [sm menuDidClose:m];
        BOOL gone = within(2, ^{ return (BOOL)(status_windows() == 0); });
        dm_set_menu_shown(1);
        BOOL again = within(2, ^{ return (BOOL)(status_windows() == 1); });
        /* ...and a menu whose close never comes (menuDidClose: lost) does not keep the item forever: the run
           loop back in its default mode means no menu is tracking, so the hide lands within 3 s */
        [sm menuWillOpen:m];
        dm_set_menu_shown(0);
        BOOL lands = within(3, ^{ return (BOOL)(status_windows() == 0); });
        dm_set_menu_shown(1);
        BOOL again2 = within(2, ^{ return (BOOL)(status_windows() == 1); });
        if (!stays || !gone || !again || !lands || !again2)
            printf("  stays while open %d, gone after close %d, back %d; no close: gone %d, back %d\n", stays, gone, again, lands, again2);
        expect("hide_waits_for_menu", stays && gone && again && lands && again2);

        /* icon_template */
        NSImage *icon = [sm statusItem].image;
        BOOL tmpl = icon && icon.isTemplate && NSEqualSizes(icon.size, NSMakeSize(16, 16));
        if (!tmpl) printf("  icon %p template %d size %s\n", (__bridge void *)icon, icon.isTemplate, NSStringFromSize(icon.size).UTF8String);
        expect("icon_template", tmpl);

        /* open_general: the last item opens System Preferences on General; the instance this test
           started is quit (by its pid). One already running is the user's: SKIP, untouched. */
        if (sysprefs().count) printf("SKIP - open_general (System Preferences is already running)\n");
        else if (index_of(m, @"Open General Preferences…") < 0) expect("open_general", NO);
        else {
            [m performActionForItemAtIndex:index_of(m, @"Open General Preferences…")];
            /* none ran before: any instance now is the one this test launched */
            __block NSRunningApplication *sp = nil;
            BOOL launched = within(10, ^{ sp = sysprefs().firstObject; return (BOOL)(sp != nil && sp.finishedLaunching); });
            __block NSString *pane = nil;
            BOOL general = launched && within(10, ^{ pane = current_pane(); return [pane isEqualToString:@"com.apple.preference.general"]; });
            /* quit it on every path: one slow to appear gets 10 s more to show up */
            if (!sp) within(10, ^{ sp = sysprefs().firstObject; return (BOOL)(sp != nil); });
            if (sp) {
                pid_t pid = sp.processIdentifier;
                [sp terminate];
                if (!within(5, ^{ return sp.terminated; })) {
                    kill(pid, SIGTERM);
                    if (!within(3, ^{ return (BOOL)(kill(pid, 0) != 0); })) kill(pid, SIGKILL);
                }
            }
            if (!general) printf("  System Preferences %s, current pane '%s'\n", !sp ? "never ran" : launched ? "running" : "slow to launch", pane.UTF8String ?: "");
            expect("open_general", general);
        }

        sm = nil;
        restore_settings();
        printf("HELPERMENU %s\n", g_fail ? "FAIL" : "OK");
    }
    return g_fail;
}
