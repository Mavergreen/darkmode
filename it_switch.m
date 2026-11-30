#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include "it_grab.h"
#include "it_fixes.h"

/* Integration test: after a switch, a window looks as it would had it been
   made in that mode (the switching design's bar, in one process). For each
   case, both ways (light to dark, dark to light): the window built in the
   target mode is grabbed, then the same window built in the other mode and
   switched is grabbed, and the two may differ by no more than the noise,
   by gates/analyze's restore rule (a pixel differs when any channel is more
   than 2/255 apart). Last line: ITSWITCH OK / ITSWITCH FAIL.
   Usage: it_switch [path/to/darkmode.dylib]
   Then what the user was doing survives a switch (IT_CASE=state), and a
   switch with 20 windows open is quick (IT_CASE=time; prints "refresh <ms>"):
   its own work under 100 ms, and its drawing no more than a plain redraw
   of the same windows (x1.25 + 10 ms): each window drawn once.
   Env: IT_SAVE=<dir> keeps every grab as <case>.<way>.<launched|switched>.<n>.png;
        IT_CASE=<name> runs only that case. */

#define NOISE 0.006

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-64s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static void (*g_act)(void), (*g_deact)(void);
static void wait_s(double s) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static void set_mode(int dark) { if (dark) g_act(); else g_deact(); }

/* gates/analyze's restore(): the share of pixels with any channel > 2 apart */
static double diff(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    if (!a || !b || [a pixelsWide] != [b pixelsWide] || [a pixelsHigh] != [b pixelsHigh]
        || [a samplesPerPixel] != [b samplesPerPixel] || [a bitsPerPixel] != 32 || [b bitsPerPixel] != 32) return 1;
    long n = 0, all = 0;
    unsigned char *pa = [a bitmapData], *pb = [b bitmapData];
    for (long y = 0; y < [a pixelsHigh]; y++) for (long x = 0; x < [a pixelsWide]; x++) {
        unsigned char *p = pa + y * [a bytesPerRow] + x * 4, *q = pb + y * [b bytesPerRow] + x * 4;
        all++;
        for (int c = 0; c < 4; c++) if (abs(p[c] - q[c]) > 2) { n++; break; }
    }
    return all ? (double)n / all : 0;
}

static NSRect g_frame = { { 120, 160 }, { 320, 220 } };

static NSWindow *window_at(NSRect f, NSUInteger style) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:f styleMask:style backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    return w;
}
static NSTextField *label(NSString *s, NSRect f, BOOL editable) {
    NSTextField *t = [[NSTextField alloc] initWithFrame:f];
    [t setStringValue:s]; [t setEditable:editable]; [t setBezeled:editable]; [t setDrawsBackground:editable];
    return t;
}

/* a table's rows */
@interface Rows : NSObject <NSTableViewDataSource> @end
@implementation Rows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return 6; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { (void)t; (void)c; return [NSString stringWithFormat:@"Row %ld", (long)r]; }
@end
static Rows *g_rows;
@interface Rows100 : NSObject <NSTableViewDataSource> @end
@implementation Rows100
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return 100; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { (void)t; (void)c; return [NSString stringWithFormat:@"Row %ld", (long)r]; }
@end

static void fill_plain(NSView *cv) {
    [cv addSubview:label(@"Name", NSMakeRect(10, 185, 60, 20), NO)];
    [cv addSubview:label(@"Some text", NSMakeRect(75, 183, 150, 22), YES)];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 50, 300, 125)];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:[[sv contentView] bounds]];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    [col setWidth:280]; [[col headerCell] setStringValue:@"Column"];
    [tv addTableColumn:col];
    if (!g_rows) g_rows = [[Rows alloc] init];
    [tv setDataSource:g_rows];
    [tv setUsesAlternatingRowBackgroundColors:YES];
    /* no scroller: an overlay one flashes its knob when the view appears or
       redraws, so one capture of a pair might catch it and the other not
       (the 0.0207 that failed cases at random), and 10.9 does not keep a
       legacy style set here. The table's content is what the switch redraws. */
    [sv setDocumentView:tv]; [sv setHasVerticalScroller:NO]; [sv setBorderType:NSBezelBorder];
    [cv addSubview:sv];
    [tv reloadData];
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(200, 10, 110, 32)];
    [b setTitle:@"Button"]; [b setBezelStyle:NSRoundedBezelStyle];
    [cv addSubview:b];
}

/* every case builds its windows (the first is made key), and may act around
   the switch (before it, after it) */
typedef struct {
    const char *name;
    NSArray *(*build)(void);
    void (*before)(NSArray *);
    void (*after)(NSArray *);
    void (*close)(NSArray *);
    int rapid;   /* the switch is the other mode, then back, then the target, at once */
} kase;

static NSArray *b_plain(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask);
    fill_plain([w contentView]);
    return @[ w ];
}
static NSArray *b_panel(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask);
    fill_plain([w contentView]);
    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(470, 160, 200, 100)
                                            styleMask:NSTitledWindowMask | NSUtilityWindowMask backing:NSBackingStoreBuffered defer:NO];
    [p setReleasedWhenClosed:NO];
    [[p contentView] addSubview:label(@"Panel", NSMakeRect(10, 60, 100, 20), NO)];
    [[p contentView] addSubview:label(@"field", NSMakeRect(10, 30, 150, 22), YES)];
    NSWindow *child = window_at(NSMakeRect(470, 300, 200, 80), NSBorderlessWindowMask);
    [[child contentView] addSubview:label(@"A child window", NSMakeRect(10, 30, 150, 20), NO)];
    [child setBackgroundColor:[NSColor windowBackgroundColor]];
    [w orderFront:nil]; [p orderFront:nil];
    [w addChildWindow:child ordered:NSWindowAbove];
    return @[ w, p, child ];
}
static void c_panel(NSArray *ws) { [ws[0] removeChildWindow:ws[2]]; }

static NSArray *b_sheet(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask);
    fill_plain([w contentView]);
    NSWindow *s = window_at(NSMakeRect(0, 0, 260, 100), NSTitledWindowMask);
    [[s contentView] addSubview:label(@"A sheet", NSMakeRect(10, 60, 100, 20), NO)];
    [[s contentView] addSubview:label(@"its field", NSMakeRect(10, 30, 150, 22), YES)];
    [w makeKeyAndOrderFront:nil];
    [w beginSheet:s completionHandler:nil];
    wait_s(0.8);
    return @[ w, s ];
}
static void c_sheet(NSArray *ws) { [ws[0] endSheet:ws[1]]; }

static CALayer *g_pic; static id g_pic_image;
static NSArray *b_layers(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask);
    NSView *cv = [w contentView];
    [cv setWantsLayer:YES];
    NSView *mid = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 220)];
    [cv addSubview:mid];
    fill_plain(mid);
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(10, 5, 150, 40)];
    [box setTitle:@"Box"];
    [mid addSubview:box];
    /* the app's own sublayer, with an image it set: a switch must leave it */
    g_pic = [CALayer layer];
    g_pic.frame = CGRectMake(250, 190, 8, 8);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:8 pixelsHigh:8
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    memset([rep bitmapData], 0x80, 8 * 8 * 4);
    g_pic_image = (id)[rep CGImage];
    g_pic.contents = g_pic_image;
    [[mid layer] addSublayer:g_pic];
    return @[ w ];
}

/* AppKit's own caches of drawing: an image drawn by a handler (its rep is
   kept), a template image in a button */
static NSArray *b_cached(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask);
    NSView *cv = [w contentView];
    NSImage *img = [NSImage imageWithSize:NSMakeSize(120, 60) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor controlBackgroundColor] set]; NSRectFill(r);
        [[NSColor textColor] set]; NSRectFill(NSInsetRect(r, 20, 20));
        return YES;
    }];
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 120, 120, 60)];
    [iv setImage:img];
    [cv addSubview:iv];
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(150, 130, 60, 32)];
    [b setImage:[NSImage imageNamed:NSImageNameActionTemplate]]; [b setBezelStyle:NSTexturedRoundedBezelStyle]; [b setTitle:@""];
    [cv addSubview:b];
    [cv addSubview:label(@"Cached", NSMakeRect(10, 20, 100, 20), NO)];
    return @[ w ];
}

static void before_min(NSArray *ws) { [ws[0] miniaturize:nil]; wait_s(1.5); }
static void after_min(NSArray *ws) { [ws[0] deminiaturize:nil]; wait_s(1.5); }
static void before_hide(NSArray *ws) { (void)ws; [NSApp hide:nil]; wait_s(1); }
static void after_hide(NSArray *ws) { (void)ws; [NSApp unhide:nil]; wait_s(1); }

static kase g_cases[] = {
    { "plain window", b_plain, NULL, NULL, NULL, 0 },
    { "panel and child window", b_panel, NULL, NULL, c_panel, 0 },
    { "sheet", b_sheet, NULL, NULL, c_sheet, 0 },
    { "layer-backed tree", b_layers, NULL, NULL, NULL, 0 },
    { "cached drawing", b_cached, NULL, NULL, NULL, 0 },
    { "minimised", b_plain, before_min, after_min, NULL, 0 },
    { "hidden app", b_plain, before_hide, after_hide, NULL, 0 },
    { "rapid double switch", b_plain, NULL, NULL, NULL, 1 },
};

static NSArray *grab_all(NSArray *ws, const char *name, const char *way, const char *which) {
    NSMutableArray *g = [NSMutableArray array];
    if (getenv("IT_DEBUG")) for (NSWindow *w in ws) {
        id fr = [w firstResponder];
        if ([fr isKindOfClass:[NSTextView class]])
            printf("  debug %s %s: editor %s draws %d bg %s\n", way, which, object_getClassName(fr), [fr drawsBackground],
                   [[[fr backgroundColor] description] UTF8String]);
        if ([fr isKindOfClass:[NSTextView class]]) {
            id cv = [fr superview];
            printf("  debug   clip %s draws %d bg %s; field draws %d bezeled %d bg %s\n", object_getClassName(cv),
                   [cv respondsToSelector:@selector(drawsBackground)] ? [cv drawsBackground] : -1,
                   [cv respondsToSelector:@selector(backgroundColor)] ? [[[cv backgroundColor] description] UTF8String] : "-",
                   [[fr delegate] drawsBackground], [[fr delegate] isBezeled], [[[[fr delegate] backgroundColor] description] UTF8String]);
        }
    }
    const char *save = getenv("IT_SAVE");
    for (NSUInteger i = 0; i < [ws count]; i++) {
        NSBitmapImageRep *r = it_grab(ws[i]);
        [g addObject:r ? (id)r : (id)[NSNull null]];
        if (save && r) {
            NSString *f = [NSString stringWithFormat:@"%s/%s.%s.%s.%lu.png", save,
                           [[[NSString stringWithUTF8String:name] stringByReplacingOccurrencesOfString:@" " withString:@"-"] UTF8String],
                           way, which, (unsigned long)i];
            [[r representationUsingType:NSPNGFileType properties:@{}] writeToFile:f atomically:YES];
        }
    }
    return g;
}
static void show(NSArray *ws) {
    for (NSWindow *w in [ws reverseObjectEnumerator]) [w orderFront:nil];
    [ws[0] makeKeyAndOrderFront:nil];
    [ws[0] makeFirstResponder:nil];   /* no blinking insertion point in either grab */
    [NSApp activateIgnoringOtherApps:YES];
}
static void close_all(kase *k, NSArray *ws) {
    if (k->close) k->close(ws);
    for (NSWindow *w in ws) [w orderOut:nil];
    wait_s(0.3);
}

static void run(kase *k, int to_dark) {
    const char *way = to_dark ? "to-dark" : "to-light";
    /* made in the target mode */
    set_mode(to_dark); wait_s(0.3);
    NSArray *L = k->build(); show(L); wait_s(0.8);
    NSArray *gl = grab_all(L, k->name, way, "launched");
    close_all(k, L);
    /* made in the other mode, then switched */
    set_mode(!to_dark); wait_s(0.3);
    NSArray *S = k->build(); show(S); wait_s(0.8);
    if (k->before) k->before(S);
    if (k->rapid) { set_mode(to_dark); set_mode(!to_dark); set_mode(to_dark); }
    else set_mode(to_dark);
    if (k->after) k->after(S);
    show(S); wait_s(0.8);
    NSArray *gs = grab_all(S, k->name, way, "switched");
    for (NSUInteger i = 0; i < [gl count]; i++) {
        id a = gl[i], b = i < [gs count] ? gs[i] : [NSNull null];
        double d = (a == [NSNull null] || b == [NSNull null]) ? 1 : diff(a, b);
        char lab[160];
        snprintf(lab, sizeof lab, "%s, %s%s: %.4f", k->name, way, i ? [[NSString stringWithFormat:@" (window %lu)", (unsigned long)i] UTF8String] : "", d);
        expect(lab, d <= NOISE);
    }
    close_all(k, S);
}

/* What the user was doing survives a switch, both ways: the field being
   typed into (first responder, text, selection), a text view's selection
   and scroll, a scrolled table, an open sheet. */
static void state_cases(void) {
    for (int to_dark = 1; to_dark >= 0; to_dark--) {
        const char *way = to_dark ? "to-dark" : "to-light";
        char lab[160];
        set_mode(!to_dark); wait_s(0.3);

        NSWindow *w = window_at(g_frame, NSTitledWindowMask);
        NSTextField *f = label(@"", NSMakeRect(10, 183, 200, 22), YES);
        [[w contentView] addSubview:f];
        [w makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
        [w makeFirstResponder:f];
        NSTextView *ed = (NSTextView *)[w fieldEditor:NO forObject:f];
        [ed insertText:@"typing here"];
        [ed setSelectedRange:NSMakeRange(1, 2)];
        wait_s(0.3);
        set_mode(to_dark); wait_s(0.3);
        snprintf(lab, sizeof lab, "typing, %s: the field is still being edited", way);
        expect(lab, [w firstResponder] == ed && [ed delegate] == (id)f);
        snprintf(lab, sizeof lab, "typing, %s: its text unchanged", way);
        expect(lab, [[ed string] isEqual:@"typing here"]);
        snprintf(lab, sizeof lab, "typing, %s: its selection unchanged", way);
        expect(lab, NSEqualRanges([ed selectedRange], NSMakeRange(1, 2)));
        [w orderOut:nil];

        set_mode(!to_dark); wait_s(0.3);
        NSWindow *tw = window_at(g_frame, NSTitledWindowMask);
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 220)];
        NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 220)];
        [tv setVerticallyResizable:YES]; [[tv textContainer] setWidthTracksTextView:YES];
        [sv setDocumentView:tv]; [sv setHasVerticalScroller:YES];
        [[tw contentView] addSubview:sv];
        NSMutableString *text = [NSMutableString string];
        for (int i = 0; i < 200; i++) [text appendFormat:@"Line %d of a long document\n", i];
        [tv setString:text];
        [tw makeKeyAndOrderFront:nil];
        [tw makeFirstResponder:tv];
        NSRange sel = NSMakeRange(2000, 15);
        [tv setSelectedRange:sel]; [tv scrollRangeToVisible:sel];
        wait_s(0.3);
        NSRect vis = [sv documentVisibleRect];
        set_mode(to_dark); wait_s(0.3);
        snprintf(lab, sizeof lab, "text view, %s: selection unchanged", way);
        expect(lab, NSEqualRanges([tv selectedRange], sel) && [tw firstResponder] == tv);
        snprintf(lab, sizeof lab, "text view, %s: scrolled where it was", way);
        expect(lab, NSEqualRects([sv documentVisibleRect], vis) && vis.origin.y > 0);
        [tw orderOut:nil];

        set_mode(!to_dark); wait_s(0.3);
        NSWindow *lw = window_at(g_frame, NSTitledWindowMask);
        NSScrollView *ls = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 220)];
        NSTableView *t = [[NSTableView alloc] initWithFrame:[[ls contentView] bounds]];
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"]; [col setWidth:280];
        [t addTableColumn:col];
        static Rows100 *many; if (!many) many = [[Rows100 alloc] init];
        [t setDataSource:many];
        [ls setDocumentView:t]; [ls setHasVerticalScroller:YES];
        [[lw contentView] addSubview:ls];
        [lw makeKeyAndOrderFront:nil];
        [t reloadData]; [t scrollRowToVisible:60];
        wait_s(0.3);
        NSRect lvis = [ls documentVisibleRect];
        set_mode(to_dark); wait_s(0.3);
        snprintf(lab, sizeof lab, "scrolled table, %s: scrolled where it was", way);
        expect(lab, NSEqualRects([ls documentVisibleRect], lvis) && lvis.origin.y > 0);
        [lw orderOut:nil];

        set_mode(!to_dark); wait_s(0.3);
        NSArray *sh = b_sheet();
        set_mode(to_dark); wait_s(0.3);
        snprintf(lab, sizeof lab, "open sheet, %s: still open", way);
        expect(lab, [sh[0] attachedSheet] == sh[1] && [sh[1] isVisible]);
        c_sheet(sh); for (NSWindow *x in sh) [x orderOut:nil];
    }
}

/* A switch with 20 windows open: its own work (the payload's, the menu
   bar's redraw included) and the drawing it leaves for the run loop, each
   the slowest of both ways, in milliseconds; and the floor, the same
   windows simply drawn again with no switch. */
typedef struct { double set, draw, floor; } timing;
static timing switch_ms(void) {
    NSMutableArray *ws = [NSMutableArray array];
    set_mode(0); wait_s(0.3);
    for (int i = 0; i < 20; i++) {
        NSWindow *w = b_plain()[0];
        [w setFrameOrigin:NSMakePoint(40 + 10 * i, 60 + 10 * i)];
        [w orderFront:nil]; [ws addObject:w];
    }
    wait_s(1);
    timing t = { 0, 0, 0 };
    for (int to_dark = 1; to_dark >= 0; to_dark--) {
        NSDate *t0 = [NSDate date];
        set_mode(to_dark);
        double set = -[t0 timeIntervalSinceNow] * 1000;
        for (NSWindow *w in ws) [w displayIfNeeded];
        double draw = -[t0 timeIntervalSinceNow] * 1000 - set;
        if (set > t.set) t.set = set;
        if (draw > t.draw) t.draw = draw;
        wait_s(0.5);
    }
    for (int k = 0; k < 2; k++) {
        NSDate *t0 = [NSDate date];
        for (NSWindow *w in ws) [w display];
        double ms = -[t0 timeIntervalSinceNow] * 1000;
        if (ms > t.floor) t.floor = ms;
        wait_s(0.3);
    }
    for (NSWindow *w in ws) [w orderOut:nil];
    return t;
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    it_fixes("it_switch", @{});
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nITSWITCH FAIL\n", lib, dlerror()); return 1; }
    g_act = dlsym(h, "dm_activate"); g_deact = dlsym(h, "dm_deactivate");
    if (!g_act || !g_deact) { printf("missing payload symbols\nITSWITCH FAIL\n"); return 1; }
    [NSApp finishLaunching];
    [NSApp activateIgnoringOtherApps:YES];
    wait_s(0.5);
    const char *only = getenv("IT_CASE");
    for (size_t i = 0; i < sizeof g_cases / sizeof g_cases[0]; i++) {
        if (only && strcmp(only, g_cases[i].name)) continue;
        run(&g_cases[i], 1);
        run(&g_cases[i], 0);
        if (g_cases[i].build == b_layers)
            expect("an image the app set on its own sublayer survives the switches", g_pic.contents == g_pic_image);
    }
    if (!only || !strcmp(only, "state")) state_cases();
    if (!only || !strcmp(only, "time")) {
        timing t = switch_ms();
        printf("refresh %.0f (switch %.0f, its drawing %.0f; a plain redraw %.0f)\n", t.set + t.draw, t.set, t.draw, t.floor);
        char lab[120];
        snprintf(lab, sizeof lab, "20 windows: the switch itself takes %.0f ms, under 100", t.set);
        expect(lab, t.set < 100);
        snprintf(lab, sizeof lab, "20 windows: its drawing %.0f ms, within a plain redraw's %.0f x1.25 + 10", t.draw, t.floor);
        expect(lab, t.draw <= t.floor * 1.25 + 10);
    }
    g_deact();
} printf("%s\n", g_fail ? "ITSWITCH FAIL" : "ITSWITCH OK"); return g_fail; }
