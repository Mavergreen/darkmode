#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <syslog.h>
#include "ds_appearance.h"

/* Integration test for ds_appearance (dm.appearance.v1), driving the module directly (nothing
   of the payload is loaded; the system's mode does not matter). The subjects and questions are
   gates/appearance-probe.m's, built the same way, so the table lines up with its artifact
   (gates/reference/appearance-macos-<ver>.txt, read from the current directory when there).
   Each case prints "ok - <name>" or "FAIL - <name> (<detail>)"; last line APPEARANCE OK /
   APPEARANCE FAIL, exit 1 on any FAIL.
   The *_inert cases each run a child of their own (IT_APPEARANCE_CHILD=<case>): with
   DM_APPEARANCE_TEST_MISSING=1 the module looks a getter up under a name that does not exist,
   with DM_APPEARANCE_TEST_NOT_DEFAULT=1 it takes the stand-in for one that is not the default.
   in_app_bundle runs one from a copy of this binary inside an .app, as an app's process is. */

static NSString *const kAqua = @"NSAppearanceNameAqua", *const kDark = @"NSAppearanceNameDarkAqua";

static int g_fail;
static void expect(const char *name, int ok, NSString *detail) {
    if (ok) printf("ok - %s\n", name);
    else { printf("FAIL - %s (%s)\n", name, [detail UTF8String]); g_fail = 1; }
}

static id send0(id o, const char *sel) { return ((id (*)(id, SEL))objc_msgSend)(o, sel_registerName(sel)); }
static id appearanceNamed(NSString *n) { return ((id (*)(id, SEL, id))objc_msgSend)(NSClassFromString(@"NSAppearance"), @selector(appearanceNamed:), n); }

/* the probe's questions */
static id effective(id o) {
    if (![o respondsToSelector:@selector(effectiveAppearance)]) return (id)@"-";
    return send0(o, "effectiveAppearance");
}
static NSString *nameOf(id a) {
    if (a == (id)@"-") return @"-";
    return a ? send0(a, "name") : @"nil";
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

static NSArray *g_subjects;   /* name, object, name, object, ... */
static NSArray *lists(void) { return @[@[kAqua, kDark], @[kAqua], @[kDark]]; }
static NSString *question(NSArray *l) { return [@"best:" stringByAppendingString:[l componentsJoinedByString:@","]]; }

/* "<subject> <question>" -> answer */
static NSDictionary *table(void) {
    NSMutableDictionary *t = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < [g_subjects count]; i += 2) {
        id o = g_subjects[i + 1];
        t[[NSString stringWithFormat:@"%@ effective", g_subjects[i]]] = nameOf(effective(o));
        for (NSArray *l in lists())
            t[[NSString stringWithFormat:@"%@ %@", g_subjects[i], question(l)]] = best(o, l);
    }
    return t;
}

/* the probe's subjects */
static void build_subjects(void) {
    NSRect r = NSMakeRect(100, 100, 300, 200);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:r styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    NSWindow *windowAqua = [[NSWindow alloc] initWithContentRect:NSOffsetRect(r, 350, 0) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSView *subview = [[NSView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
    NSView *viewDark = [[NSView alloc] initWithFrame:NSMakeRect(100, 10, 100, 100)];
    NSView *subviewInDark = [[NSView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
    NSView *viewInAqua = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    [window setContentView:view];
    [view addSubview:subview];
    [view addSubview:viewDark];
    [viewDark addSubview:subviewInDark];
    [windowAqua setContentView:viewInAqua];
    ((void (*)(id, SEL, id))objc_msgSend)(windowAqua, @selector(setAppearance:), appearanceNamed(kAqua));
    ((void (*)(id, SEL, id))objc_msgSend)(viewDark, @selector(setAppearance:), appearanceNamed(kDark));
    [window orderFront:nil];
    [windowAqua orderFront:nil];
    g_subjects = [@[@"app", NSApp, @"window", window, @"view", view, @"subview", subview,
                    @"window-aqua", windowAqua, @"view-in-aqua", viewInAqua,
                    @"view-dark", viewDark, @"subview-in-dark", subviewInDark] retain];
}

static id recaulk_effective(id self, SEL _cmd) { (void)self; (void)_cmd; return appearanceNamed(kAqua); }
static id g_app_appearance;
static id app_appearance(id self, SEL _cmd) { (void)self; (void)_cmd; return g_app_appearance; }

static NSData *render(NSView *v) {
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:[v bounds]];
    [v cacheDisplayInRect:[v bounds] toBitmapImageRep:r];
    return [NSData dataWithBytes:[r bitmapData] length:[r bytesPerRow] * [r pixelsHigh]];
}
/* A window set to <appearance> with a button and a text field: their renders, and whether the
   field's cell is opaque (10.9 makes it not, and smooths its text otherwise, for any appearance
   that is not the default). */
static NSArray *drawn_under(id appearance) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 400, 260, 100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(setAppearance:), appearance);
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(20, 10, 120, 32)];
    [b setBezelStyle:NSRoundedBezelStyle];
    [b setTitle:@"Button"];
    NSTextField *t = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 60, 200, 22)];
    [t setStringValue:@"Hello text"];
    [[w contentView] addSubview:b];
    [[w contentView] addSubview:t];
    [w orderFront:nil];
    NSArray *d = @[render(b), render(t), @([[t cell] isOpaque])];
    [w orderOut:nil];
    return d;
}

/* current_drawing_in_drawrect: what +currentDrawingAppearance answers inside drawRect:, drawn with
   cacheDisplayInRect:toBitmapImageRep: in a window with nothing set (dark, then light) and in one
   set to Aqua while dark */
static NSString *g_drawn;
@interface ITDrawRecorder : NSView @end
@implementation ITDrawRecorder
- (void)drawRect:(NSRect)r {
    (void)r;
    [g_drawn release];
    g_drawn = [nameOf(send0(NSClassFromString(@"NSAppearance"), "currentDrawingAppearance")) retain];
}
@end
static NSString *drawn_in(id appearance) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 400, 100, 60) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    if (appearance) ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(setAppearance:), appearance);
    NSView *v = [[[ITDrawRecorder alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)] autorelease];
    [w setContentView:v];
    [w orderFront:nil];
    [g_drawn release];
    g_drawn = nil;
    render(v);
    NSString *got = g_drawn ? [[g_drawn copy] autorelease] : @"(not drawn)";
    [w orderOut:nil];
    [w close];
    [w release];
    return got;
}
static void current_drawing_in_drawrect(void) {
    ds_appearance_set_dark(1);
    NSString *dark = drawn_in(nil), *aquaInDark = drawn_in(appearanceNamed(kAqua));
    ds_appearance_set_dark(0);
    NSString *light = drawn_in(nil);
    expect("current_drawing_in_drawrect", [dark isEqual:kDark] && [light isEqual:kAqua] && [aquaInDark isEqual:kAqua],
          [NSString stringWithFormat:@"dark %@, light %@, Aqua window in dark %@", dark, light, aquaInDark]);
}

/* Where <now> differs from 10.9's own answers <own>: only where 10.9 had an answer (not "-",
   a method it lacks and the module adds), and not for keys <skip> says. */
static NSString *differences(NSDictionary *own, NSDictionary *now, BOOL (^skip)(NSString *key)) {
    NSMutableArray *d = [NSMutableArray array];
    for (NSString *k in [[own allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([own[k] isEqual:@"-"] || (skip && skip(k))) continue;
        if (![own[k] isEqual:now[k]]) [d addObject:[NSString stringWithFormat:@"%@: %@, not %@", k, now[k], own[k]]];
    }
    return [d componentsJoinedByString:@"; "];
}

static NSString *artifact(void) {
    NSArray *all = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"gates/reference" error:NULL] sortedArrayUsingSelector:@selector(compare:)];
    NSString *found = nil;
    for (NSString *f in all) if ([f hasPrefix:@"appearance-macos-"] && [f hasSuffix:@".txt"]) found = f;
    return found ? [@"gates/reference" stringByAppendingPathComponent:found] : nil;
}

/* Aqua's own answer to best:<list> */
static NSString *aquaBest(NSString *q) {
    return [[[q substringFromIndex:5] componentsSeparatedByString:@","] containsObject:kAqua] ? kAqua : @"nil";
}

static void matches_mojave(void) {
    NSString *path = artifact();
    if (!path) {
        printf("regenerate: /usr/bin/clang -fobjc-arc -framework Cocoa -o appearance-probe appearance-probe.m && ./appearance-probe --switch > gates/reference/appearance-macos-<ver>.txt, on macOS 10.14+ (reference/ARTIFACTS.md)\n");
        expect("matches_mojave", 1, nil);
        return;
    }
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    NSDictionary *mode[2];
    for (int dark = 0; dark < 2; dark++) { ds_appearance_set_dark(dark); mode[dark] = table(); }
    NSMutableDictionary *theirs[2] = { [NSMutableDictionary dictionary], [NSMutableDictionary dictionary] };
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray *f = [line componentsSeparatedByString:@" "];
        if ([f count] != 4 || !([f[0] isEqual:@"light"] || [f[0] isEqual:@"dark"])) continue;   /* events, blanks */
        int dark = [f[0] isEqual:@"dark"];
        NSString *k = [NSString stringWithFormat:@"%@ %@", f[1], f[2]];
        theirs[dark][k] = f[3];
        [rows addObject:@[@(dark), f[1], f[2], f[3]]];
    }
    NSMutableArray *d = [NSMutableArray array];
    for (NSArray *r in rows) {
        int dark = [r[0] intValue];
        NSString *subject = r[1], *q = r[2], *want = r[3];
        NSString *k = [NSString stringWithFormat:@"%@ %@", subject, q], *got = mode[dark][k];
        if ([want isEqual:@"-"] || [want isEqual:got]) continue;
        /* light stays 10.9's own: nil where Mojave says Aqua, and so nothing to ask */
        NSString *ownEffective = mode[0][[subject stringByAppendingString:@" effective"]];
        BOOL mojaveAqua = [theirs[0][[subject stringByAppendingString:@" effective"]] isEqual:kAqua];
        if (!dark && mojaveAqua && [ownEffective isEqual:@"nil"]) {
            if ([q isEqual:@"effective"] && [got isEqual:@"nil"]) continue;
            if ([q hasPrefix:@"best:"] && [got isEqual:@"nil-receiver"] && [want isEqual:aquaBest(q)]) continue;
        }
        [d addObject:[NSString stringWithFormat:@"%s %@: %@, Mojave %@", dark ? "dark" : "light", k, got ? got : @"(none)", want]];
    }
    ds_appearance_set_dark(0);
    expect("matches_mojave", [rows count] && ![d count],
          [rows count] ? [d componentsJoinedByString:@"; "] : [path stringByAppendingString:@": no rows"]);
}

static id no_appearance(id self, SEL _cmd) { (void)self; (void)_cmd; return nil; }
static int recaulk_int(id self, SEL _cmd) { (void)self; (void)_cmd; return 0; }

/* An inert case's child (IT_APPEARANCE_CHILD=<case>): one window and view, install twice, then
   prints what it saw. */
static int inert_child(const char *which) {
    openlog("it_appearance", LOG_PERROR, LOG_USER);
    [NSApplication sharedApplication];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 200, 100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [[w contentView] addSubview:v];
    if (!strcmp(which, "inherited_getter_inert")) {   /* NSView's getter as if inherited from NSResponder's */
        class_addMethod([NSResponder class], @selector(effectiveAppearance), (IMP)no_appearance, "@16@0:8");
        method_setImplementation(class_getInstanceMethod([NSView class], @selector(effectiveAppearance)), (IMP)no_appearance);
    }
    if (!strcmp(which, "recaulk_other_kind_inert"))   /* an -[NSApplication effectiveAppearance] returning an int */
        class_addMethod([NSApplication class], @selector(effectiveAppearance), (IMP)recaulk_int, "i16@0:8");
    if (!strcmp(which, "in_app_bundle"))   /* where it runs: an .app, or the test proves nothing */
        printf("child bundle %s\n", [[[NSBundle mainBundle] bundlePath] UTF8String]);
    NSString *before = [NSString stringWithFormat:@"%@ %@ %@", nameOf(effective(w)), nameOf(effective(v)), nameOf(effective(NSApp))];
    int first, again;
    @autoreleasepool { first = ds_appearance_install(); again = ds_appearance_install(); }
    ds_appearance_set_dark(1);
    NSString *after = [NSString stringWithFormat:@"%@ %@ %@", nameOf(effective(w)), nameOf(effective(v)), nameOf(effective(NSApp))];
    BOOL bestAdded = [appearanceNamed(kAqua) respondsToSelector:sel_registerName("bestMatchFromAppearancesWithNames:")];
    fflush(stderr);
    printf("child install=%d again=%d own=%d best-added=%d standin-class=%d (%s / %s)\n", first, again, [before isEqual:after], bestAdded,
           objc_getClass("DSAppearanceDarkAqua") != Nil, [before UTF8String], [after UTF8String]);
    return 0;
}

/* <name>: in a child (with <env> too), install returns 0 twice and logs one line, leaves no
   stand-in class and adds nothing, and the answers stay 10.9's own. */
static void inert_case(NSString *name, NSDictionary *env) {
    NSTask *t = [[[NSTask alloc] init] autorelease];
    NSPipe *p = [NSPipe pipe];
    NSMutableDictionary *e = [[[[NSProcessInfo processInfo] environment] mutableCopy] autorelease];
    [e addEntriesFromDictionary:env];
    e[@"IT_APPEARANCE_CHILD"] = name;
    [t setLaunchPath:[[NSBundle mainBundle] executablePath]];
    [t setEnvironment:e];
    [t setStandardOutput:p];
    [t setStandardError:p];
    [t launch];
    NSData *data = [[p fileHandleForReading] readDataToEndOfFile];
    [t waitUntilExit];
    NSString *out = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    NSUInteger logs = 0;
    BOOL saw = NO;
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        if ([l rangeOfString:@"darkmode: appearance: "].location != NSNotFound) logs++;
        if ([l hasPrefix:@"child install=0 again=0 own=1 best-added=0 standin-class=0 "]) saw = YES;
    }
    expect([name UTF8String], [t terminationStatus] == 0 && saw && logs == 1,
          [NSString stringWithFormat:@"exit %d, %lu log lines: %@", [t terminationStatus], (unsigned long)logs,
           [[out stringByReplacingOccurrencesOfString:@"\n" withString:@" | "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]]);
}
/* in_app_bundle: the module in an app's process (a main bundle that is an .app, as every app MIP
   loads it into; this binary alone has none), copied into a temporary IT.app and run as a child:
   it installs, with no log line, and dark answers Dark Aqua */
static void in_app_bundle(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"it_appearance-%d", getpid()]];
    NSString *contents = [dir stringByAppendingPathComponent:@"IT.app/Contents"], *exe = [contents stringByAppendingPathComponent:@"MacOS/it_appearance"];
    BOOL made = [fm createDirectoryAtPath:[exe stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL]
        && [@{@"CFBundleIdentifier": @"dev.mavergreen.darkmode.it-appearance", @"CFBundleExecutable": @"it_appearance", @"CFBundlePackageType": @"APPL"}
               writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES]
        && [fm copyItemAtPath:[[NSBundle mainBundle] executablePath] toPath:exe error:NULL];
    NSString *out = @"";
    int status = -1;
    if (made) {
        NSTask *t = [[[NSTask alloc] init] autorelease];
        NSPipe *p = [NSPipe pipe];
        NSMutableDictionary *e = [[[[NSProcessInfo processInfo] environment] mutableCopy] autorelease];
        e[@"IT_APPEARANCE_CHILD"] = @"in_app_bundle";
        [t setLaunchPath:exe];
        [t setEnvironment:e];
        [t setStandardOutput:p];
        [t setStandardError:p];
        [t launch];
        NSData *data = [[p fileHandleForReading] readDataToEndOfFile];
        [t waitUntilExit];
        status = [t terminationStatus];
        out = [@"\n" stringByAppendingString:[[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease]];
    }
    [fm removeItemAtPath:dir error:NULL];
    BOOL inApp = NO;
    for (NSString *l in [out componentsSeparatedByString:@"\n"])
        if ([l hasPrefix:@"child bundle "] && [l hasSuffix:@"/IT.app"]) inApp = YES;
    expect("in_app_bundle", made && status == 0 && inApp && [out rangeOfString:@"darkmode: appearance: "].location == NSNotFound
           && [out rangeOfString:@"\nchild install=1 again=1 own=0 best-added=1 standin-class=1 (nil nil - / NSAppearanceNameDarkAqua NSAppearanceNameDarkAqua NSAppearanceNameDarkAqua)\n"].location != NSNotFound,
           [NSString stringWithFormat:@"made %d, exit %d: %@", made, status, [[out stringByReplacingOccurrencesOfString:@"\n" withString:@" | "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]]);
}

int main(void) {
    @autoreleasepool {
        if (getenv("IT_APPEARANCE_CHILD")) return inert_child(getenv("IT_APPEARANCE_CHILD"));
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        build_subjects();
        NSDictionary *own = table();

        /* Recaulk's: an -[NSApplication effectiveAppearance] already there, answering Aqua */
        class_addMethod([NSApplication class], @selector(effectiveAppearance), (IMP)recaulk_effective, "@16@0:8");
        int first = ds_appearance_install();
        expect("installs", first == 1 && ds_appearance_install() == 1, [NSString stringWithFormat:@"install %d", first]);
        if (first != 1) { printf("APPEARANCE FAIL\n"); return 1; }

        /* light: 10.9's own where it had an answer (the app has 10.9's default, Aqua) */
        ds_appearance_set_dark(0);
        NSDictionary *light = table();
        NSString *d = differences(own, light, ^BOOL(NSString *k) { return [k hasPrefix:@"app "]; });
        expect("light_unchanged", ![d length] && [light[@"app effective"] isEqual:kAqua] && !ds_appearance_is_dark_answer(),
              [NSString stringWithFormat:@"%@ app %@", d, light[@"app effective"]]);

        ds_appearance_set_dark(1);
        NSDictionary *dark = table();
        NSMutableArray *bad = [NSMutableArray array];
        for (NSString *s in @[@"app", @"window", @"view", @"subview"])
            for (NSString *q in @[@"effective", @"best:NSAppearanceNameAqua,NSAppearanceNameDarkAqua"]) {
                NSString *k = [NSString stringWithFormat:@"%@ %@", s, q];
                if (![dark[k] isEqual:kDark]) [bad addObject:[NSString stringWithFormat:@"%@: %@", k, dark[k]]];
            }
        expect("dark_answers", ![bad count] && ds_appearance_is_dark_answer(), [bad componentsJoinedByString:@"; "]);

        expect("explicit_aqua_window_stays", [dark[@"window-aqua effective"] isEqual:kAqua] && [dark[@"view-in-aqua effective"] isEqual:kAqua],
              [NSString stringWithFormat:@"window-aqua %@, view-in-aqua %@", dark[@"window-aqua effective"], dark[@"view-in-aqua effective"]]);

        expect("explicit_dark_view", [light[@"view-dark effective"] isEqual:kDark] && [light[@"subview-in-dark effective"] isEqual:kDark]
              && [light[@"view-dark best:NSAppearanceNameAqua,NSAppearanceNameDarkAqua"] isEqual:kDark],
              [NSString stringWithFormat:@"view-dark %@, subview-in-dark %@", light[@"view-dark effective"], light[@"subview-in-dark effective"]]);

        matches_mojave();

        ds_appearance_set_dark(1);
        id standin = effective(g_subjects[3]);
        id aqua = appearanceNamed(kAqua);
        BOOL isStandin = standin && standin != aqua && [nameOf(standin) isEqual:kDark];
        BOOL same = isStandin && [drawn_under(standin) isEqual:drawn_under(aqua)];
        ds_appearance_set_dark(0);
        expect("stand_in_draws_aqua", same, isStandin ? @"the button, the text field or its opacity differs" : [NSString stringWithFormat:@"no stand-in: %@", nameOf(standin)]);

        ds_appearance_set_dark(1);
        NSString *app = nameOf(effective(NSApp));
        expect("recaulk_app_method_replaced", [app isEqual:kDark], app);

        /* an NSApplication with its own appearance answers it; nil, darkmode's */
        class_addMethod([NSApplication class], @selector(appearance), (IMP)app_appearance, "@16@0:8");
        g_app_appearance = aqua;
        NSString *set = nameOf(effective(NSApp));
        g_app_appearance = nil;
        NSString *unset = nameOf(effective(NSApp));
        ds_appearance_set_dark(0);
        expect("app_own_appearance", [set isEqual:kAqua] && [unset isEqual:kDark], [NSString stringWithFormat:@"set %@, unset %@", set, unset]);
        current_drawing_in_drawrect();

        in_app_bundle();

        inert_case(@"missing_internal_inert", @{@"DM_APPEARANCE_TEST_MISSING": @"1"});
        inert_case(@"standin_not_default_inert", @{@"DM_APPEARANCE_TEST_NOT_DEFAULT": @"1"});
        inert_case(@"inherited_getter_inert", @{});
        inert_case(@"recaulk_other_kind_inert", @{});

        printf("APPEARANCE %s\n", g_fail ? "FAIL" : "OK");
        return g_fail;
    }
}
