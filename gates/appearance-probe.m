/* appearance-probe [--switch [--answers]]: what an app is told about its appearance, the way Mojave
   taught apps to ask. One program for 10.9 and 10.14: built against either SDK (sends that
   one SDK lacks go through objc_msgSend), so on Mojave it must be built with Mojave's SDK
   (an app linked before 10.14 is always Aqua there).

   Subjects: app; window (titled, nothing set) with view (its content view) and subview;
   view-dark (inside window, set to Dark Aqua) with subview-in-dark; window-aqua (set to
   Aqua) with view-in-aqua. Questions: effective (the name of effectiveAppearance, nil, or
   "-" where the receiver cannot answer) and best:<names> (bestMatchFromAppearancesWithNames:).

   It switches the system itself: to light, then prints the table as "light <subject>
   <question> <answer>", to dark and prints it as "dark ...", sorted. With --switch it then
   watches each subject (KVO on effectiveAppearance, viewDidChangeEffectiveAppearance, the
   distributed AppleInterfaceThemeChangedNotification) while it switches to dark and back to
   light, printing "event <n> <subject> <kind>" in arrival order; with --answers each event
   line also carries what every subject answers at that moment (" | <subject>=<A|D|nil|-> ..."). Every switch waits for the
   theme notification (5 s at most). Whatever happens, it puts the mode back as it found it;
   if that fails it says so on stderr and exits 3 (2 when a switch during the probe failed).
   On 10.14 the switch is SkyLight's (osascript as a fallback); on 10.9 it is
   `darkmode dark|light` ($DARKMODE, default darkmode on PATH). */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>

#ifndef MAC_OS_X_VERSION_10_12
#define NSWindowStyleMaskTitled NSTitledWindowMask
#endif

static NSString *const kAqua = @"NSAppearanceNameAqua", *const kDark = @"NSAppearanceNameDarkAqua";
static NSMutableArray *gEvents;
static int gWatching;        /* record events */
static unsigned gThemeNotes; /* AppleInterfaceThemeChangedNotification count */
static NSMapTable *gNames;   /* object -> subject name */

static NSString *subjectOf(id o) { NSString *n = [gNames objectForKey:o]; return n ? n : @"?"; }
static NSArray *gSubjects;   /* name, object, name, object ... (for --answers) */
static id effective(id o);
static NSString *answers(void) {
    NSMutableString *r = [NSMutableString string];
    for (NSUInteger i = 0; i < [gSubjects count]; i += 2) {
        id a = effective(gSubjects[i + 1]);
        [r appendFormat:@" %@=%@", gSubjects[i], a == (id)@"-" ? @"-" : !a ? @"nil" : [[a name] isEqual:kDark] ? @"D" : @"A"];
    }
    return r;
}
static void event(id o, NSString *kind) {
    if (gWatching) [gEvents addObject:[NSString stringWithFormat:@"%@ %@%@", subjectOf(o), kind, gSubjects ? [@" |" stringByAppendingString:answers()] : @""]];
}

@interface PRView : NSView @end
@implementation PRView
- (void)viewDidChangeEffectiveAppearance { event(self, @"viewDidChangeEffectiveAppearance"); }
@end

@interface PRObserver : NSObject @end
@implementation PRObserver
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
    event(o, [c[NSKeyValueChangeNotificationIsPriorKey] boolValue] ? @"kvo-will" : @"kvo-did");
}
- (void)themeNote:(NSNotification *)n { gThemeNotes++; if (gWatching) [gEvents addObject:@"system theme-note"]; }
@end

static id effective(id o) {
    if (![o respondsToSelector:@selector(effectiveAppearance)]) return (id)@"-";
    return ((id (*)(id, SEL))objc_msgSend)(o, @selector(effectiveAppearance));
}
static NSString *nameOf(id a) {
    if (a == (id)@"-") return @"-";
    return a ? [a name] : @"nil";
}
static NSString *best(id o, NSArray *names) {
    id a = effective(o);
    if (a == (id)@"-") return @"-";
    if (!a) return @"nil-receiver";
    SEL s = sel_registerName("bestMatchFromAppearancesWithNames:");
    if (![a respondsToSelector:s]) return @"-";
    NSString *r = ((id (*)(id, SEL, id))objc_msgSend)(a, s, names);
    return r ? r : @"nil";
}

/* Run the loop until done() or the timeout; returns done(). */
static int pumpUntil(double timeout, BOOL (^done)(void)) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!done() && [until timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    return done();
}
static void runTask(NSTask *t) {
    [t launch];
    pumpUntil(30, ^BOOL { return ![t isRunning]; });
}

static int systemIsDark(void) {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication);
    int dark = v && CFGetTypeID(v) == CFStringGetTypeID() && CFStringCompare(v, CFSTR("Dark"), kCFCompareCaseInsensitive) == kCFCompareEqualTo;
    if (v) CFRelease(v);
    return dark;
}

/* Switch the system and wait until this app has been told (the theme notification, which
   on 10.14 comes after AppKit has announced the change). Already there: nothing to do. */
static int setSystemDark(int dark) {
    if (systemIsDark() == dark) return 1;
    unsigned notes = gThemeNotes;
    if (NSAppKitVersionNumber >= 1671) {   /* 10.14 */
        void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        void (*sls)(bool) = sky ? (void (*)(bool))dlsym(sky, "SLSSetAppearanceThemeLegacy") : NULL;
        if (sls) sls(dark);
        else {
            NSString *s = [NSString stringWithFormat:@"tell application \"System Events\" to tell appearance preferences to set dark mode to %s", dark ? "true" : "false"];
            NSTask *t = [[NSTask alloc] init];
            [t setLaunchPath:@"/usr/bin/osascript"];
            [t setArguments:@[@"-e", s]];
            runTask(t);
        }
    } else {
        const char *dm = getenv("DARKMODE");
        NSString *path = dm ? @(dm) : @"darkmode";
        NSTask *t = [[NSTask alloc] init];
        [t setLaunchPath:@"/usr/bin/env"];
        [t setArguments:@[path, dark ? @"dark" : @"light"]];
        [t setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
        runTask(t);
    }
    return pumpUntil(5, ^BOOL { return gThemeNotes != notes && systemIsDark() == dark; });
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int watch = argc > 1 && !strcmp(argv[1], "--switch"), withAnswers = watch && argc > 2 && !strcmp(argv[2], "--answers");
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        gEvents = [NSMutableArray array];
        gNames = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];

        NSRect r = NSMakeRect(100, 100, 300, 200);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        NSWindow *windowAqua = [[NSWindow alloc] initWithContentRect:NSOffsetRect(r, 350, 0) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        PRView *view = [[PRView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        PRView *subview = [[PRView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
        PRView *viewDark = [[PRView alloc] initWithFrame:NSMakeRect(100, 10, 100, 100)];
        PRView *subviewInDark = [[PRView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
        PRView *viewInAqua = [[PRView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        [window setContentView:view];
        [view addSubview:subview];
        [view addSubview:viewDark];
        [viewDark addSubview:subviewInDark];
        [windowAqua setContentView:viewInAqua];
        [windowAqua setAppearance:[NSAppearance appearanceNamed:kAqua]];
        [viewDark setAppearance:[NSAppearance appearanceNamed:kDark]];
        [window orderFront:nil];
        [windowAqua orderFront:nil];

        NSArray *subjects = @[@"app", NSApp, @"window", window, @"view", view, @"subview", subview,
                              @"window-aqua", windowAqua, @"view-in-aqua", viewInAqua,
                              @"view-dark", viewDark, @"subview-in-dark", subviewInDark];
        if (withAnswers) gSubjects = subjects;
        for (NSUInteger i = 0; i < [subjects count]; i += 2) [gNames setObject:subjects[i] forKey:subjects[i + 1]];
        NSArray *lists = @[@[kAqua, kDark], @[kAqua], @[kDark]];

        PRObserver *obs = [PRObserver new];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:obs selector:@selector(themeNote:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
        int startedDark = systemIsDark(), rc = 0;
        NSMutableArray *out = [NSMutableArray array];
        for (int dark = 0; dark < 2 && !rc; dark++) {
            if (!setSystemDark(dark)) { fprintf(stderr, "appearance-probe: could not switch the system %s\n", dark ? "dark" : "light"); rc = 2; break; }
            NSMutableArray *rows = [NSMutableArray array];
            for (NSUInteger i = 0; i < [subjects count]; i += 2) {
                id o = subjects[i + 1];
                [rows addObject:[NSString stringWithFormat:@"%s %@ effective %@", dark ? "dark" : "light", subjects[i], nameOf(effective(o))]];
                for (NSArray *l in lists)
                    [rows addObject:[NSString stringWithFormat:@"%s %@ best:%@ %@", dark ? "dark" : "light", subjects[i], [l componentsJoinedByString:@","], best(o, l)]];
            }
            [out addObjectsFromArray:[rows sortedArrayUsingSelector:@selector(compare:)]];
        }

        if (watch && !rc) {
            if (!setSystemDark(0)) { fprintf(stderr, "appearance-probe: could not switch the system light\n"); rc = 2; }
            else {
                for (NSUInteger i = 0; i < [subjects count]; i += 2)
                    if ([subjects[i + 1] respondsToSelector:@selector(effectiveAppearance)])
                        [subjects[i + 1] addObserver:obs forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionPrior context:NULL];
                gWatching = 1;
                const char *way[] = {"light", "dark"};
                for (int dark = 1; dark >= 0 && !rc; dark--) {
                    [gEvents addObject:dark ? @"system switch-dark" : @"system switch-light"];
                    if (!setSystemDark(dark)) { fprintf(stderr, "appearance-probe: could not switch the system %s\n", way[dark]); rc = 2; }
                }
                gWatching = 0;
                for (NSUInteger i = 0; i < [subjects count]; i += 2)
                    if ([subjects[i + 1] respondsToSelector:@selector(effectiveAppearance)])
                        [subjects[i + 1] removeObserver:obs forKeyPath:@"effectiveAppearance"];
                for (NSUInteger i = 0; i < [gEvents count]; i++) [out addObject:[NSString stringWithFormat:@"event %lu %@", (unsigned long)i + 1, gEvents[i]]];
            }
        }
        if (!setSystemDark(startedDark)) {
            fprintf(stderr, "appearance-probe: could not put the system back to %s\n", startedDark ? "dark" : "light");
            rc = 3;
        }
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:obs];
        if (!rc) for (NSString *l in out) printf("%s\n", [l UTF8String]);
        return rc;
    }
}
