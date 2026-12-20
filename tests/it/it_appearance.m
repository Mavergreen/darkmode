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
   switch_storm runs one too: an observer that keeps switching back, which must not hang, and
   in_app_bundle one from a copy of this binary inside an .app, as an app's process is.
   The switch cases (switch_events onwards) watch what a switch announces the way the probe
   watches Mojave's: a KVO observer (prior and after) on each subject's effectiveAppearance and
   the views' viewDidChangeEffectiveAppearance. webview_follows needs a WKWebView (AquaWebKit,
   Task 5); without one it prints "skip - webview_follows". */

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

/* KVO events and callbacks on any object, counted: "<kind> <pointer>" */
static NSCountedSet *g_counted;

/* what a switch announces: "<subject> <kind>" in arrival order, and what each saw then */
static NSMutableArray *g_events, *g_saw;
static NSString *subjectOf(id o) {
    for (NSUInteger i = 0; i < [g_subjects count]; i += 2) if (g_subjects[i + 1] == o) return g_subjects[i];
    return nil;
}
static void event(id o, NSString *kind) {
    NSString *s = subjectOf(o);
    if (!g_events || !s) return;
    [g_events addObject:[NSString stringWithFormat:@"%@ %@", s, kind]];
    [g_saw addObject:nameOf(effective(o))];
}
@interface ITView : NSView @end
@implementation ITView
static char kLastSaw;
- (void)viewDidChangeEffectiveAppearance {
    event(self, @"viewDidChangeEffectiveAppearance");
    [g_counted addObject:[NSString stringWithFormat:@"callback %p", self]];
    objc_setAssociatedObject(self, &kLastSaw, nameOf(effective(self)), OBJC_ASSOCIATION_RETAIN);
}
- (void)setNeedsDisplay:(BOOL)flag {
    if (flag) [g_counted addObject:[NSString stringWithFormat:@"redraw %p", self]];
    [super setNeedsDisplay:flag];
}
@end
@interface ITCounter : NSObject @end
@implementation ITCounter
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
    (void)k; (void)x;
    [g_counted addObject:[NSString stringWithFormat:@"%@ %p", [c[NSKeyValueChangeNotificationIsPriorKey] boolValue] ? @"kvo-will" : @"kvo-did", o]];
}
@end
static int g_reenter = -1;   /* the switch an observer asks for, once, from window's did-change */
static NSMutableDictionary *g_inside;   /* "app"/"window" -> what the others answered in its did-change */
static NSString *answers_of(NSArray *names) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *n in names) {
        NSUInteger i = [g_subjects indexOfObject:n];
        [a addObject:[NSString stringWithFormat:@"%@=%@", n, nameOf(effective(g_subjects[i + 1]))]];
    }
    return [a componentsJoinedByString:@","];
}
@interface ITObserver : NSObject @end
@implementation ITObserver
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
    (void)k; (void)x;
    BOOL prior = [c[NSKeyValueChangeNotificationIsPriorKey] boolValue];
    event(o, prior ? @"kvo-will" : @"kvo-did");
    NSString *s = subjectOf(o);
    if (!prior && g_inside && [s isEqual:@"app"]) g_inside[s] = answers_of(@[@"window", @"view", @"subview"]);
    if (!prior && g_inside && [s isEqual:@"window"]) g_inside[s] = answers_of(@[@"view"]);
    if (!prior && g_reenter >= 0 && [subjectOf(o) isEqual:@"window"]) { int to = g_reenter; g_reenter = -1; ds_appearance_set_dark(to); }
}
@end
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
    NSView *view = [[ITView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSView *subview = [[ITView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
    NSView *viewDark = [[ITView alloc] initWithFrame:NSMakeRect(100, 10, 100, 100)];
    NSView *subviewInDark = [[ITView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
    NSView *viewInAqua = [[ITView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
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

/* Run the loop until done() or <timeout> seconds; returns done(). */
static BOOL pump(double timeout, BOOL (^done)(void)) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!(done && done()) && [until timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    return done && done();
}

/* KVO on every subject's effectiveAppearance, prior and after, from now until unwatch() */
static ITObserver *g_observer;
static void watch(void) {
    if (!g_observer) g_observer = [ITObserver new];
    for (NSUInteger i = 0; i < [g_subjects count]; i += 2)
        [g_subjects[i + 1] addObserver:g_observer forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionPrior context:NULL];
    g_events = [NSMutableArray new];
    g_saw = [NSMutableArray new];
}
static void unwatch(void) {
    for (NSUInteger i = 0; i < [g_subjects count]; i += 2)
        [g_subjects[i + 1] removeObserver:g_observer forKeyPath:@"effectiveAppearance"];
    [g_events release]; [g_saw release];
    g_events = g_saw = nil;
}

/* Mojave's events from the artifact, each way ("switch-dark", "switch-light"): "<subject>
   <kind>" in arrival order (any " | answers" after them dropped); the theme notification
   (darkmode's tool posts its own) left out */
static NSDictionary *mojave_events(NSString *path) {
    NSMutableDictionary *ways = [NSMutableDictionary dictionary];
    NSMutableArray *way = nil;
    for (NSString *line in [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"]) {
        NSArray *f = [[line componentsSeparatedByString:@" |"][0] componentsSeparatedByString:@" "];
        if ([f count] != 4 || ![f[0] isEqual:@"event"]) continue;
        if ([f[2] isEqual:@"system"]) {
            if ([f[3] hasPrefix:@"switch-"]) ways[f[3]] = way = [NSMutableArray array];
            continue;
        }
        [way addObject:[NSString stringWithFormat:@"%@ %@", f[2], f[3]]];
    }
    return ways;
}

/* One way of a switch: set_dark(<dark>) watched. What should arrive, per Mojave: for every
   subject one object at a time, KVO will then did, will seeing the answer before and did the
   one after; a view whose answer changed then viewDidChangeEffectiveAppearance, seeing the new;
   the app first, then each window followed by its own views depth first. In the app's
   did-change the windows and views still answer the old appearance, in a window's its views do
   (Mojave, measured with appearance-probe --switch --answers). With the artifact's events
   <mojave>, the whole sequence is Mojave's. Returns what differs. */
static NSArray *switch_way(int dark, NSArray *mojave) {
    NSDictionary *before = table();
    watch();
    g_inside = [NSMutableDictionary dictionary];
    ds_appearance_set_dark(dark);
    NSArray *events = [[g_events copy] autorelease], *saw = [[g_saw copy] autorelease];
    NSDictionary *inside = g_inside;
    g_inside = nil;
    unwatch();
    NSDictionary *after = table();
    NSMutableArray *bad = [NSMutableArray array];
    NSMutableDictionary *kinds = [NSMutableDictionary dictionary];
    NSMutableArray *willOrder = [NSMutableArray array];
    for (NSUInteger i = 0; i < [events count]; i++) {
        NSArray *f = [events[i] componentsSeparatedByString:@" "];
        NSString *s = f[0], *kind = f[1], *k = [s stringByAppendingString:@" effective"];
        if (!kinds[s]) kinds[s] = [NSMutableArray array];
        [kinds[s] addObject:kind];
        NSString *prev = i ? events[i - 1] : @"";
        NSString *want = [kind isEqual:@"kvo-will"] ? before[k] : after[k];
        if (![saw[i] isEqual:want]) [bad addObject:[NSString stringWithFormat:@"%@ saw %@, not %@", events[i], saw[i], want]];
        if ([kind isEqual:@"kvo-will"]) [willOrder addObject:s];
        if ([kind isEqual:@"kvo-did"] && ![prev isEqual:[s stringByAppendingString:@" kvo-will"]])
            [bad addObject:[NSString stringWithFormat:@"%@ after %@", events[i], prev]];
        if ([kind isEqual:@"viewDidChangeEffectiveAppearance"] && ![prev isEqual:[s stringByAppendingString:@" kvo-did"]])
            [bad addObject:[NSString stringWithFormat:@"%@ after %@", events[i], prev]];
    }
    for (NSUInteger i = 0; i < [g_subjects count]; i += 2) {
        NSString *s = g_subjects[i], *k = [s stringByAppendingString:@" effective"];
        BOOL view = [g_subjects[i + 1] isKindOfClass:[NSView class]];
        NSMutableArray *want = [NSMutableArray arrayWithObjects:@"kvo-will", @"kvo-did", nil];
        if (view && ![before[k] isEqual:after[k]]) [want addObject:@"viewDidChangeEffectiveAppearance"];
        NSArray *got = kinds[s] ? kinds[s] : @[];
        if (![got isEqual:want]) [bad addObject:[NSString stringWithFormat:@"%@: %@, not %@", s, [got componentsJoinedByString:@","], [want componentsJoinedByString:@","]]];
    }
    NSArray *tree = @[@"window", @"view", @"subview", @"view-dark", @"subview-in-dark"], *treeAqua = @[@"window-aqua", @"view-in-aqua"];
    NSArray *order = [@[@"app"] arrayByAddingObjectsFromArray:[tree arrayByAddingObjectsFromArray:treeAqua]];
    NSArray *orderAquaFirst = [@[@"app"] arrayByAddingObjectsFromArray:[treeAqua arrayByAddingObjectsFromArray:tree]];
    if (![willOrder isEqual:order] && ![willOrder isEqual:orderAquaFirst])
        [bad addObject:[NSString stringWithFormat:@"told in the order %@", [willOrder componentsJoinedByString:@","]]];
    NSString *old = before[@"window effective"], *oldView = before[@"view effective"];
    NSString *inApp = [NSString stringWithFormat:@"window=%@,view=%@,subview=%@", old, oldView, before[@"subview effective"]];
    NSString *inWindow = [NSString stringWithFormat:@"view=%@", oldView];
    if (![inside[@"app"] isEqual:inApp]) [bad addObject:[NSString stringWithFormat:@"in app's did-change: %@, not %@", inside[@"app"], inApp]];
    if (![inside[@"window"] isEqual:inWindow]) [bad addObject:[NSString stringWithFormat:@"in window's did-change: %@, not %@", inside[@"window"], inWindow]];
    if (mojave && ![events isEqual:mojave])
        [bad addObject:[NSString stringWithFormat:@"%@, Mojave %@", [events componentsJoinedByString:@","], [mojave componentsJoinedByString:@","]]];
    return bad;
}

static void switch_events(void) {
    NSString *path = artifact();
    NSDictionary *mojave = path ? mojave_events(path) : nil;
    if (!path) printf("regenerate: (switch_events) as for matches_mojave: ./appearance-probe --switch > gates/reference/appearance-macos-<ver>.txt, on macOS 10.14+ (reference/ARTIFACTS.md)\n");
    if (path && !([mojave[@"switch-dark"] count] && [mojave[@"switch-light"] count])) {
        expect("switch_events", 0, [path stringByAppendingString:@": no events each way"]);
        return;
    }
    ds_appearance_set_dark(0);
    NSMutableArray *bad = [NSMutableArray array];
    for (NSString *d in switch_way(1, mojave[@"switch-dark"])) [bad addObject:[@"dark: " stringByAppendingString:d]];
    for (NSString *d in switch_way(0, mojave[@"switch-light"])) [bad addObject:[@"light: " stringByAppendingString:d]];
    expect("switch_events", ![bad count], [bad componentsJoinedByString:@"; "]);
}

static void no_events_when_unchanged(void) {
    ds_appearance_set_dark(1);
    watch();
    ds_appearance_set_dark(1);
    NSString *got = [g_events componentsJoinedByString:@","];
    unwatch();
    ds_appearance_set_dark(0);
    expect("no_events_when_unchanged", ![got length], got);
}

/* a switch asked for while one is announced (an observer's run loop, say) is not lost: it
   follows once the first is told everywhere */
static void switch_during_switch(void) {
    ds_appearance_set_dark(0);
    watch();
    g_reenter = 0;
    ds_appearance_set_dark(1);
    NSArray *events = [[g_events copy] autorelease];
    unwatch();
    g_reenter = -1;
    NSString *now = nameOf(effective(g_subjects[5]));
    NSUInteger wills = 0;
    for (NSString *e in events) if ([e isEqual:@"view kvo-will"]) wills++;
    int dark = ds_appearance_is_dark_answer();
    ds_appearance_set_dark(0);
    expect("switch_during_switch", [now isEqual:@"nil"] && wills == 2 && !dark,
          [NSString stringWithFormat:@"view %@ after, told %lu times", now, (unsigned long)wills]);
}

/* a view added while dark answers dark, and light once light again (10.9's own, nil): what it
   cached from its superviews is not kept */
static void late_view_current(void) {
    ds_appearance_set_dark(1);
    NSView *late = [[[ITView alloc] initWithFrame:NSMakeRect(60, 60, 20, 20)] autorelease];
    [g_subjects[5] addSubview:late];   /* view, in window */
    NSString *dark = nameOf(effective(late));
    ds_appearance_set_dark(0);
    NSString *light = nameOf(effective(late));
    [late removeFromSuperview];
    expect("late_view_current", [dark isEqual:kDark] && [light isEqual:@"nil"], [NSString stringWithFormat:@"dark %@, light %@", dark, light]);
}

/* a window out while the switch happens answers dark once in, and its view was told */
static void hidden_window_current(void) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 400, 200, 100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    NSView *v = [[[ITView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)] autorelease];
    [[w contentView] addSubview:v];
    [w orderFront:nil];
    [w orderOut:nil];
    ds_appearance_set_dark(1);
    [w orderFront:nil];
    NSString *win = nameOf(effective(w)), *view = nameOf(effective(v)), *told = objc_getAssociatedObject(v, &kLastSaw);
    ds_appearance_set_dark(0);
    [w close];
    [w release];
    expect("hidden_window_current", [win isEqual:kDark] && [view isEqual:kDark] && [told isEqual:kDark],
          [NSString stringWithFormat:@"window %@, view %@, its last callback saw %@", win, view, told]);
}

/* An appearance set to the stand-in (an app's `x.appearance = y.effectiveAppearance` while
   dark) is set: on a window (<onWindow>), or on a view, the subtree stays dark once light, as on
   Mojave. The switch tells those views (the KVO pair) but nothing changed for them: no callback,
   no setNeedsDisplay:YES of their own. */
static void standin_kept(const char *name, BOOL onWindow) {
    ds_appearance_set_dark(1);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 400, 200, 100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    NSView *top = [[[ITView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)] autorelease];
    NSView *set = [[[ITView alloc] initWithFrame:NSMakeRect(10, 10, 100, 80)] autorelease];
    NSView *sub = [[[ITView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)] autorelease];
    [w setContentView:top];
    [top addSubview:set];
    [set addSubview:sub];
    id standin = onWindow ? effective(NSApp) : effective(top);
    ((void (*)(id, SEL, id))objc_msgSend)(onWindow ? (id)w : (id)set, @selector(setAppearance:), standin);
    [w orderFront:nil];
    NSArray *watched = onWindow ? @[top, set, sub] : @[set, sub];
    ITCounter *c = [[ITCounter new] autorelease];
    g_counted = [NSCountedSet set];
    for (NSView *v in watched) [v addObserver:c forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionPrior context:NULL];
    ds_appearance_set_dark(0);
    NSMutableArray *bad = [NSMutableArray array];
    if (![nameOf(standin) isEqual:kDark]) [bad addObject:[NSString stringWithFormat:@"set %@", nameOf(standin)]];
    for (NSView *v in watched) {
        NSString *n = nameOf(effective(v));
        NSUInteger will = [g_counted countForObject:[NSString stringWithFormat:@"kvo-will %p", v]];
        NSUInteger did = [g_counted countForObject:[NSString stringWithFormat:@"kvo-did %p", v]];
        NSUInteger told = [g_counted countForObject:[NSString stringWithFormat:@"callback %p", v]];
        NSUInteger redraw = [g_counted countForObject:[NSString stringWithFormat:@"redraw %p", v]];
        if (![n isEqual:kDark] || will != 1 || did != 1 || told || redraw)
            [bad addObject:[NSString stringWithFormat:@"%@ %@: will %lu did %lu callback %lu redraw %lu", v == top ? @"content" : v == set ? @"set" : @"sub",
                            n, (unsigned long)will, (unsigned long)did, (unsigned long)told, (unsigned long)redraw]];
        [v removeObserver:c forKeyPath:@"effectiveAppearance"];
    }
    g_counted = nil;
    [w orderOut:nil];
    [w close];
    [w release];
    expect(name, ![bad count], [bad componentsJoinedByString:@"; "]);
}

static void set_dark_later(void *dark) { ds_appearance_set_dark((int)(intptr_t)dark); }

/* a switch asked for on another thread happens on the main thread, announced */
static void off_main_switch(void) {
    ds_appearance_set_dark(0);
    watch();
    dispatch_async_f(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), (void *)1, set_dark_later);
    BOOL switched = pump(3, ^BOOL { return ds_appearance_is_dark_answer(); });
    BOOL told = [g_events containsObject:@"view viewDidChangeEffectiveAppearance"];
    unwatch();
    ds_appearance_set_dark(0);
    expect("off_main_switch", switched && told, [NSString stringWithFormat:@"switched %d, view told %d", switched, told]);
}

/* switch_storm's child: an observer that switches back from every window's did-change; the
   switch returns, told the window 8 times, and logs one line */
static int g_storm;
@interface ITStorm : NSObject @end
@implementation ITStorm
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
    (void)k; (void)o; (void)x;
    if ([c[NSKeyValueChangeNotificationIsPriorKey] boolValue]) return;
    g_storm++;
    ds_appearance_set_dark(ds_appearance_is_dark_answer());   /* the old mode again */
}
@end
static int storm_child(void) {
    openlog("it_appearance", LOG_PERROR, LOG_USER);
    [NSApplication sharedApplication];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 200, 100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    int installed = ds_appearance_install();
    [w addObserver:[ITStorm new] forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionPrior context:NULL];
    ds_appearance_set_dark(1);
    fflush(stderr);
    printf("child storm returned installed=%d told=%d end\n", installed, g_storm);
    return 0;
}

/* AquaWebKit's WKWebView answers prefers-color-scheme as the switch says. 10.9.5's own WebKit
   (Safari 9's) has a WKWebView too, which knows nothing of the media query: AquaWebKit is told
   apart as mavericks-paseo's preinstall does, by its WKAquaWebKitLayerHostingView. */
static void webview_follows(void) {
    Class wk = NSClassFromString(@"WKWebView"), conf = NSClassFromString(@"WKWebViewConfiguration");
    if (!wk || !conf || !NSClassFromString(@"WKAquaWebKitLayerHostingView")) {
        printf("skip - webview_follows (AquaWebKit is not installed)\n");
        return;
    }
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 400, 200, 100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    id web = ((id (*)(id, SEL, NSRect, id))objc_msgSend)([wk alloc], sel_registerName("initWithFrame:configuration:"), NSMakeRect(0, 0, 200, 100), [[conf new] autorelease]);
    [[w contentView] addSubview:web];
    [w orderFront:nil];
    ((id (*)(id, SEL, id, id))objc_msgSend)(web, sel_registerName("loadHTMLString:baseURL:"),
        @"<style>body{background:#fff}@media (prefers-color-scheme:dark){body{background:#000}}</style>", nil);
    BOOL loaded = pump(10, ^BOOL { return !((signed char (*)(id, SEL))objc_msgSend)(web, sel_registerName("isLoading")); });
    NSString *(^ask)(void) = ^NSString *{
        __block NSString *r = nil;
        ((void (*)(id, SEL, id, id))objc_msgSend)(web, sel_registerName("evaluateJavaScript:completionHandler:"),
            @"matchMedia('(prefers-color-scheme: dark)').matches", ^(id v, NSError *e) { r = [(e ? [e localizedDescription] : [v description]) copy]; });
        pump(5, ^BOOL { return r != nil; });
        return r ? [r autorelease] : @"no answer";
    };
    ds_appearance_set_dark(1);
    pump(0.3, nil);
    NSString *dark = ask();
    ds_appearance_set_dark(0);
    pump(0.3, nil);
    NSString *light = ask();
    [web removeFromSuperview];
    [web release];
    [w close];
    [w release];
    expect("webview_follows", loaded && [dark isEqual:@"1"] && [light isEqual:@"0"],
          [NSString stringWithFormat:@"loaded %d, dark %@, light %@", loaded, dark, light]);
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

/* <name>: in a child (with <env> too), install returns 0 twice and logs one line (saying
   <why>, when given: which check failed), leaves no stand-in class and adds nothing, and the
   answers stay 10.9's own. */
static void child_case(NSString *name, NSDictionary *env, NSString *want, NSString *why) {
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
    BOOL saw = NO, said = !why;
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        if ([l rangeOfString:@"darkmode: appearance: "].location != NSNotFound) logs++;
        if (why && [l rangeOfString:[@"darkmode: appearance: " stringByAppendingString:why]].location != NSNotFound) said = YES;
        if ([l hasPrefix:want]) saw = YES;
    }
    expect([name UTF8String], [t terminationStatus] == 0 && saw && said && logs == 1,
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
static void inert_case(NSString *name, NSDictionary *env, NSString *why) {
    child_case(name, env, @"child install=0 again=0 own=1 best-added=0 standin-class=0 ", why);
}

int main(void) {
    @autoreleasepool {
        if (getenv("IT_APPEARANCE_CHILD") && !strcmp(getenv("IT_APPEARANCE_CHILD"), "switch_storm")) return storm_child();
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

        switch_events();
        no_events_when_unchanged();
        switch_during_switch();
        late_view_current();
        hidden_window_current();
        standin_kept("standin_window_kept", YES);
        standin_kept("standin_view_kept", NO);
        off_main_switch();
        child_case(@"switch_storm", @{}, @"child storm returned installed=1 told=8 end", nil);
        webview_follows();
        in_app_bundle();

        inert_case(@"missing_internal_inert", @{@"DM_APPEARANCE_TEST_MISSING": @"1"}, @"no -[NSView effectiveAppearance]");
        inert_case(@"standin_not_default_inert", @{@"DM_APPEARANCE_TEST_NOT_DEFAULT": @"1"}, @"the stand-in is not the default Aqua (as the test asked)");
        inert_case(@"inherited_getter_inert", @{}, @"no -[NSView effectiveAppearance]");
        inert_case(@"recaulk_other_kind_inert", @{}, @"an -[NSApplication effectiveAppearance] of another kind");

        printf("APPEARANCE %s\n", g_fail ? "FAIL" : "OK");
        return g_fail;
    }
}
