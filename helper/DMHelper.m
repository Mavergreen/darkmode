/* platform: macOS-only -- Dark Mode.app */
#import "DMHelper.h"
#import "DMPlace.h"
#import "DMStatusMenu.h"
#include <IOKit/IOKitLib.h>
#include <notify.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/time.h>
#include "ds_schedule.h"
#include "ds_toggle.h"

static double real_now(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec + tv.tv_usec / 1e6;
}

/* Seconds since the last keyboard or mouse event: IOHIDSystem's HIDIdleTime, in ns. If IOKit cannot
   say, 0 (the user never looks idle: a due switch waits for wake or login, never lands mid-work),
   logged once. */
static double hid_idle_seconds(void)
{
    static BOOL logged;
    double secs = -1;
    io_service_t hid = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("IOHIDSystem"));
    if (hid) {
        CFTypeRef v = IORegistryEntryCreateCFProperty(hid, CFSTR("HIDIdleTime"), kCFAllocatorDefault, 0);
        if (v) {
            uint64_t ns = 0;
            BOOL ok = NO;
            if (CFGetTypeID(v) == CFNumberGetTypeID()) ok = CFNumberGetValue(v, kCFNumberSInt64Type, &ns);
            else if (CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength(v) == sizeof ns) {
                CFDataGetBytes(v, CFRangeMake(0, sizeof ns), (UInt8 *)&ns);
                ok = YES;
            }
            if (ok) secs = ns / 1e9;
            CFRelease(v);
        }
        IOObjectRelease(hid);
    }
    if (secs >= 0) return secs;
    if (!logged) {
        logged = YES;
        NSLog(@"Dark Mode: cannot read the idle time (IOHIDSystem HIDIdleTime): Auto switches only at wake and login");
    }
    return 0;
}

/* What one step sees, gathered before ds_auto_step asks for it. */
typedef struct {
    time_t   now;
    double   idle;
    int      have_place;
    ds_place place;
} dm_step_view;

static time_t view_now(void *ctx) { return ((dm_step_view *)ctx)->now; }
static double view_idle(void *ctx) { return ((dm_step_view *)ctx)->idle; }
static int view_place(void *ctx, ds_place *out)
{
    dm_step_view *v = ctx;
    if (!v->have_place) return -1;
    *out = v->place;
    return 0;
}

@implementation DMHelper {
    DMPlace *_place;
    DMStatusMenu *_statusMenu;   /* the menu-bar item: it follows the settings itself */
    dispatch_source_t _timer;
    BOOL _autoOn;
    BOOL _menuShown;         /* the menu checkbox, as last seen: its post is no reason to switch now */
    int _notifyToken;
    NSString *_noteWritten;
    /* the test hook's fake clock */
    NSString *_sourcesPath;
    long long _fakeBase;     /* the file's now, as last read */
    double _fakeAnchor;      /* the real time it was first read */
    BOOL _fakeRead;
    double _fakeIdle;
    NSString *_fakeFix;      /* the file's third line, "<lat> <lon>", as last taken */
}

- (void)log:(NSString *)fmt, ...
{
    if (!_sourcesPath) return;
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    fprintf(stderr, "dm-helper: %s\n", s.UTF8String);
    fflush(stderr);
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    (void)note;
    const char *src = getenv("DM_HELPER_SOURCES");
    if (src && *src) _sourcesPath = [NSString stringWithUTF8String:src];

    _statusMenu = [[DMStatusMenu alloc] init];

    __weak DMHelper *weakSelf = self;
    _place = [[DMPlace alloc] initWithChange:^{ [weakSelf locationChanged]; }];

    notify_register_dispatch(DM_NOTIFY_KEY, &_notifyToken, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        [weakSelf settingChanged];
    });
    /* on the main queue, where everything of the helper's runs: Foundation does not promise which
       thread posts the clock and time-zone notifications */
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    NSOperationQueue *main = [NSOperationQueue mainQueue];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserverForName:NSWorkspaceDidWakeNotification object:nil
        queue:main usingBlock:^(NSNotification *n) {
        (void)n;
        [weakSelf replan:YES];   /* wake: the right mode before the user starts working */
    }];
    [nc addObserverForName:NSSystemClockDidChangeNotification object:nil queue:main usingBlock:^(NSNotification *n) {
        (void)n;
        [weakSelf replan:NO];
    }];
    [nc addObserverForName:NSSystemTimeZoneDidChangeNotification object:nil queue:main usingBlock:^(NSNotification *n) {
        (void)n;
        [NSTimeZone resetSystemTimeZone];
        [weakSelf replan:NO];
    }];

    _autoOn = dm_auto_is_on();
    _menuShown = dm_menu_shown() != 0;
    if (_autoOn) {
        /* login: the right mode before the user starts working (and no location question at login
           unless the user already said yes: keepLocating) */
        [self replan:YES];
    } else {
        [self log:@"auto off"];
    }
}

/* Auto read fresh, against what the helper last acted on: the on and off paths, shared by the
   notification and by every step (a step may run before a hand switch's notification arrives). */
- (BOOL)autoStillOn
{
    BOOL on = dm_auto_is_on() != 0;
    if (!on && _autoOn) {
        _autoOn = NO;
        [self cancelTimer];
        [_place stopLocating];
        [self log:@"auto off"];
    }
    return on;
}

/* DM_NOTIFY_KEY: the mode or Auto changed, by anyone (our own switches included). */
- (void)settingChanged
{
    BOOL was = _autoOn, menu = dm_menu_shown() != 0, menuChanged = menu != _menuShown;
    _menuShown = menu;
    if (![self autoStillOn]) return;
    if (!was) {
        _autoOn = YES;
        [_place autoTurnedOn];   /* the user's own action: the place to ask for a location */
        [self replan:YES];   /* Auto just turned on: no idle wait */
    } else {
        /* Posts coalesce: one with Auto on, as it was, may be a quick off-then-on, or `darkmode auto`
           again; both are Auto turned on, so at once. Only the menu checkbox's post is not, and
           neither is the echo of our own switch (the mode then matches the sun: no switch either way). */
        [self replan:!menuChanged];
    }
}

/* A new fix. The first one after no place, or after another source (the Date & Time city, the
   zone's), is Auto's first real chance to apply where the Mac is: at once, as Auto turned on is. */
- (void)locationChanged
{
    [self replan:![_noteWritten isEqualToString:@"Using your location"]];
}

- (void)cancelTimer
{
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
}

/* The test hook's sources: the file's two lines; the fake clock runs on from each new now. */
- (void)readSources:(dm_step_view *)v
{
    NSString *text = [NSString stringWithContentsOfFile:_sourcesPath encoding:NSUTF8StringEncoding error:NULL];
    NSArray *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    if (lines.count >= 2) {
        NSScanner *a = [NSScanner scannerWithString:lines[0]], *b = [NSScanner scannerWithString:lines[1]];
        long long now;
        double idle;
        if ([a scanLongLong:&now] && [b scanDouble:&idle]) {
            if (!_fakeRead || now != _fakeBase) {
                _fakeBase = now;
                _fakeAnchor = real_now();
                _fakeRead = YES;
            }
            _fakeIdle = idle;
        }
    }
    /* an optional third line, "<lat> <lon>": a location fix, delivered as Core Location would
       (after this step: the fix re-plans) when it differs from the last */
    NSString *fix = lines.count >= 3 ? [lines[2] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] : @"";
    if (fix.length && ![fix isEqualToString:_fakeFix]) {
        NSScanner *f = [NSScanner scannerWithString:fix];
        double lat, lon;
        if ([f scanDouble:&lat] && [f scanDouble:&lon]) {
            _fakeFix = fix;
            DMPlace *place = _place;
            dispatch_async(dispatch_get_main_queue(), ^{ [place takeFixLatitude:lat longitude:lon]; });
        }
    }
    v->now = _fakeRead ? (time_t)(_fakeBase + (long long)(real_now() - _fakeAnchor)) : time(NULL);
    v->idle = _fakeIdle;
}

- (void)notePlace:(NSString *)note
{
    if ([note isEqualToString:_noteWritten]) return;
    CFPreferencesSetValue(CFSTR(DM_PLACE_KEY), (__bridge CFStringRef)note, CFSTR(DM_DOMAIN),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(CFSTR(DM_DOMAIN), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    notify_post(DM_PLACE_NOTE);   /* the General pane's note, if it is open */
    _noteWritten = note;
    [self log:@"place %@", note];
}

/* One step of Auto, then the timer for the next. */
- (void)replan:(BOOL)immediate
{
    if (!_autoOn || ![self autoStillOn]) return;
    [_place keepLocating];   /* Location Services may have come back on since */
    dm_step_view v = { 0 };
    if (_sourcesPath) [self readSources:&v];
    else { v.now = time(NULL); v.idle = hid_idle_seconds(); }
    NSString *note = nil;
    v.have_place = [_place resolve:&v.place note:&note];
    [self notePlace:note];

    ds_auto_sources s = { view_now, view_idle, view_place, &v };
    int dark = dm_mode_is_dark();
    time_t recheck = 0;
    ds_auto_action a = ds_auto_step(&s, dark, immediate, &recheck);
    [self log:@"step now=%lld idle=%.0f dark=%d immediate=%d -> %s recheck=%lld", (long long)v.now, v.idle,
              dark, immediate ? 1 : 0, a == DS_AUTO_DARK ? "DARK" : a == DS_AUTO_LIGHT ? "LIGHT" : "WAIT",
              (long long)recheck];
    if (a != DS_AUTO_WAIT) {
        /* a hand switch may have landed since the step began: it wins */
        if (![self autoStillOn]) return;
        dm_apply_mode(a == DS_AUTO_DARK);
    }

    double wait = (double)(recheck - v.now);
    if (_sourcesPath && wait > 1) wait = 1;   /* the test changes the file under us: look each second */
    if (wait < 1) wait = 1;
    [self cancelTimer];
    /* wall-clock and strict: it fires at the sun's time, through sleep and App Nap's coalescing */
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_main_queue());
    __weak DMHelper *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf replan:NO]; });
    dispatch_source_set_timer(_timer, dispatch_walltime(NULL, (int64_t)(wait * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(_timer);
}

@end
