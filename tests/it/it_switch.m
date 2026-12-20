#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <notify.h>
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
   And a notification that changes no mode (the menu checkbox's, Auto turned on while the mode
   already matches the sun) redraws nothing (IT_CASE=same).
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

/* a view-based table (Finder's list): a text field per cell */
@interface ViewRows : Rows100 <NSTableViewDelegate> @end
@implementation ViewRows
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    (void)t; (void)c;
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 17)];
    [f setBordered:NO]; [f setEditable:NO]; [f setDrawsBackground:NO];
    [f setStringValue:[NSString stringWithFormat:@"Row %ld", (long)r]];
    return f;
}
@end
/* the brightest of the visible rows' layer backgrounds (-1: none has one) */
static double rows_lum(NSTableView *t) {
    double hi = -1;
    for (NSInteger r = 0; r < 6; r++) {
        NSTableRowView *v = [t rowViewAtRow:r makeIfNecessary:NO];
        CGColorRef c = v ? [[v layer] backgroundColor] : NULL;
        if (!c) continue;
        NSColor *n = [[NSColor colorWithCGColor:c] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
        double l = n ? ([n redComponent] + [n greenComponent] + [n blueComponent]) / 3 : -1;
        if (l > hi) hi = l;
    }
    return hi;
}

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
/* a window of its own clear background (a popover's, Calendar's event
   popover): launched dark it stays clear around what it draws */
static NSArray *b_clear(void) {
    NSWindow *w = window_at(g_frame, NSBorderlessWindowMask);
    [w setOpaque:NO]; [w setBackgroundColor:[NSColor clearColor]];
    NSBox *b = [[NSBox alloc] initWithFrame:NSMakeRect(40, 40, 240, 140)];
    [b setBoxType:NSBoxCustom]; [b setFillColor:[NSColor whiteColor]]; [b setBorderType:NSNoBorder];
    [[w contentView] addSubview:b];
    return @[ w ];
}
/* a popover (Calendar's event popover), shown from a button: its frame
   view draws the body and the arrow */
static NSPopover *g_popover;
static NSArray *b_popover(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask);
    fill_plain([w contentView]);
    NSButton *anchor = [[w contentView] subviews].lastObject;   /* fill_plain's button */
    NSViewController *vc = [[NSViewController alloc] init];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 90)];
    [v addSubview:label(@"A popover", NSMakeRect(10, 55, 150, 20), NO)];
    [v addSubview:label(@"its field", NSMakeRect(10, 20, 150, 22), YES)];
    [vc setView:v];
    g_popover = [[NSPopover alloc] init];
    [g_popover setContentViewController:vc];
    [g_popover setBehavior:NSPopoverBehaviorApplicationDefined];
    [g_popover setAnimates:NO];
    [w makeKeyAndOrderFront:nil];
    [g_popover showRelativeToRect:[anchor bounds] ofView:anchor preferredEdge:NSMaxYEdge];
    wait_s(0.5);
    return @[ w, [v window] ];
}
static void c_popover(NSArray *ws) { (void)ws; [g_popover close]; g_popover = nil; }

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

/* a window's bottom bar (Font Book's, Contacts'): its content border,
   drawn by the frame; and the same in a layer-backed frame */
static NSArray *b_bottombar(void) {
    NSWindow *w = window_at(g_frame, NSTitledWindowMask);
    [w setAutorecalculatesContentBorderThickness:NO forEdge:NSMinYEdge];
    [w setContentBorderThickness:32 forEdge:NSMinYEdge];
    [[w contentView] addSubview:label(@"207 Fonts", NSMakeRect(120, 6, 100, 20), NO)];
    return @[ w ];
}
static NSArray *b_bottombar_layer(void) {
    NSArray *ws = b_bottombar();
    [[[ws[0] contentView] superview] setWantsLayer:YES];
    return ws;
}

static void before_min(NSArray *ws) { [ws[0] miniaturize:nil]; wait_s(1.5); }
static void after_min(NSArray *ws) { [ws[0] deminiaturize:nil]; wait_s(1.5); }
static void before_hide(NSArray *ws) { (void)ws; [NSApp hide:nil]; wait_s(1); }
static void after_hide(NSArray *ws) { (void)ws; [NSApp unhide:nil]; wait_s(1); }

static kase g_cases[] = {
    { "plain window", b_plain, NULL, NULL, NULL, 0 },
    { "panel and child window", b_panel, NULL, NULL, c_panel, 0 },
    { "clear window", b_clear, NULL, NULL, NULL, 0 },
    { "popover", b_popover, NULL, NULL, c_popover, 0 },
    { "sheet", b_sheet, NULL, NULL, c_sheet, 0 },
    { "layer-backed tree", b_layers, NULL, NULL, NULL, 0 },
    { "cached drawing", b_cached, NULL, NULL, NULL, 0 },
    { "bottom bar", b_bottombar, NULL, NULL, NULL, 0 },
    { "bottom bar, layer-backed frame", b_bottombar_layer, NULL, NULL, NULL, 0 },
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
/* the mean grey of a square of a grab, in window points from the bottom-right */
static double grey_at(NSBitmapImageRep *r, NSWindow *w, double fromright, double frombottom) {
    double k = [r pixelsWide] / [w frame].size.width, sum = 0; int n = 0;
    for (int dy = -2; dy <= 2; dy++) for (int dx = -2; dx <= 2; dx++) {
        NSColor *c = [r colorAtX:(NSInteger)([r pixelsWide] - fromright * k) + dx y:(NSInteger)([r pixelsHigh] - frombottom * k) + dy];
        sum += ([c redComponent] + [c greenComponent] + [c blueComponent]) / 3; n++;
    }
    return sum / n;
}
/* how far apart two same-sized areas of a grab are: the mean of each
   channel's difference (0..1), areas in window points from the bottom-left */
static double area_diff(NSBitmapImageRep *r, NSWindow *w, NSRect a, NSRect b) {
    double k = [r pixelsWide] / [w frame].size.width, sum = 0; long n = 0;
    NSInteger h = [r pixelsHigh];
    for (NSInteger dy = 0; dy < (NSInteger)(a.size.height * k); dy++)
        for (NSInteger dx = 0; dx < (NSInteger)(a.size.width * k); dx++) {
            NSUInteger p[4], q[4];
            [r getPixel:p atX:(NSInteger)(a.origin.x * k) + dx y:h - 1 - ((NSInteger)(a.origin.y * k) + dy)];
            [r getPixel:q atX:(NSInteger)(b.origin.x * k) + dx y:h - 1 - ((NSInteger)(b.origin.y * k) + dy)];
            for (int c = 0; c < 3; c++) sum += fabs((double)p[c] - (double)q[c]) / 255;
            n += 3;
        }
    return n ? sum / n : 1;
}
/* an empty field and an untitled button, at x in a view */
static void controls_at(NSView *v) {
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 60, 120, 22)];
    [f setBezeled:YES]; [f setEditable:YES]; [f setStringValue:@""];
    [v addSubview:f];
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(10, 15, 120, 32)];
    [b setBezelStyle:NSRoundedBezelStyle]; [b setTitle:@""];
    [v addSubview:b];
}
static void state_cases(void) {
    /* the corner between legacy scrollers: native Dark draws it a flat square
       7% white over the content (0.183 over 0.118), not Aqua's white. Made
       light first: its art is kept on a layer, and one drawn dark earlier in
       the process would be found again */
    for (int made_dark = 0; made_dark <= 1; made_dark++) {
        set_mode(made_dark); wait_s(0.3);
        NSWindow *w = window_at(NSMakeRect(200, 200, 300, 200), NSTitledWindowMask);
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:[[w contentView] bounds]];
        [sv setScrollerStyle:NSScrollerStyleLegacy]; [sv setHasVerticalScroller:YES]; [sv setHasHorizontalScroller:YES];
        [sv setDocumentView:[[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 600, 600)]];
        [w setContentView:sv]; [w orderFront:nil]; wait_s(0.8);
        if (!made_dark) set_mode(1), wait_s(0.8);
        NSBitmapImageRep *r = it_grab(w);
        double corner = r ? grey_at(r, w, 7, 7) : 1, content = r ? grey_at(r, w, 150, 100) : 1;
        char lab[160];
        snprintf(lab, sizeof lab, "scroll corner, %s: dark, over its content (%.3f over %.3f)", made_dark ? "made dark" : "to-dark", corner, content);
        expect(lab, corner < 0.3 && corner > content + 0.02);
        [w orderOut:nil];
    }
    /* controls in a layer-backed view (Messages' sign-in, Calendar's
       toolbar) draw their bezels as layer contents AppKit keeps for the
       whole process, by look but not by our mode: after a switch they draw
       the same as the same controls drawn directly, beside them */
    for (int made_dark = 1; made_dark >= 0; made_dark--) {
        set_mode(made_dark); wait_s(0.3);
        NSWindow *w = window_at(NSMakeRect(200, 200, 300, 100), NSTitledWindowMask);
        NSView *direct = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 150, 100)];
        NSView *layered = [[NSView alloc] initWithFrame:NSMakeRect(150, 0, 150, 100)];
        [layered setWantsLayer:YES];
        controls_at(direct); controls_at(layered);
        [[w contentView] addSubview:direct]; [[w contentView] addSubview:layered];
        [w orderFront:nil]; wait_s(0.8);
        set_mode(!made_dark); wait_s(0.8);
        NSBitmapImageRep *r = it_grab(w);
        double d = r ? area_diff(r, w, NSMakeRect(5, 10, 130, 77), NSMakeRect(155, 10, 130, 77)) : 1;
        char lab[160];
        snprintf(lab, sizeof lab, "layer-backed controls, %s: drawn as the same drawn directly (%.4f)", made_dark ? "to-light" : "to-dark", d);
        expect(lab, d <= NOISE);
        [w orderOut:nil];
    }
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

        /* Finder's list: a view-based table with alternating rows in a
           layer-backed tree; its row views hold their colour in their layer */
        set_mode(!to_dark); wait_s(0.3);
        NSWindow *rw = window_at(g_frame, NSTitledWindowMask);
        [[rw contentView] setWantsLayer:YES];
        NSScrollView *rs = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 220)];
        NSTableView *rt = [[NSTableView alloc] initWithFrame:[[rs contentView] bounds]];
        NSTableColumn *rc = [[NSTableColumn alloc] initWithIdentifier:@"c"]; [rc setWidth:280];
        [rt addTableColumn:rc];
        static ViewRows *vr; if (!vr) vr = [[ViewRows alloc] init];
        [rt setDataSource:vr]; [rt setDelegate:vr];
        [rt setUsesAlternatingRowBackgroundColors:YES];
        [rs setDocumentView:rt];
        [[rw contentView] addSubview:rs];
        [rw makeKeyAndOrderFront:nil];
        [rt reloadData]; [rw display]; wait_s(0.3);
        double launched = rows_lum(rt);
        set_mode(to_dark); wait_s(0.3); [rw display];
        double switched = rows_lum(rt);
        snprintf(lab, sizeof lab, "view-based rows, made %s: their layers %s (%.2f)", to_dark ? "light" : "dark",
                 to_dark ? "light" : "dark", launched);
        expect(lab, to_dark ? launched > 0.85 : (launched >= 0 && launched < 0.25));
        snprintf(lab, sizeof lab, "view-based rows, %s: their layers %s (%.2f)", way, to_dark ? "dark" : "light", switched);
        expect(lab, to_dark ? (switched >= 0 && switched < 0.25) : switched > 0.85);
        [rt setDelegate:nil]; [rt setDataSource:nil];
        [rw close];   /* gone, not ordered out: its layer tree would weigh on "time" */

        /* Contacts' lists: view-based, no layers, no alternating rows; a row
           view takes its table's background when AppKit makes it, and drew it
           launched (Contacts' sidebar kept its light-made rows clear in dark) */
        set_mode(!to_dark); wait_s(0.3);
        NSWindow *pw = window_at(g_frame, NSTitledWindowMask);
        NSScrollView *ps = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 220)];
        NSTableView *pt = [[NSTableView alloc] initWithFrame:[[ps contentView] bounds]];
        NSTableColumn *pc = [[NSTableColumn alloc] initWithIdentifier:@"c"]; [pc setWidth:280];
        [pt addTableColumn:pc];
        [pt setDataSource:vr]; [pt setDelegate:vr];
        [ps setDocumentView:pt];
        [[pw contentView] addSubview:ps];
        [pw makeKeyAndOrderFront:nil];
        [pt reloadData]; [pw display]; wait_s(0.3);
        set_mode(to_dark); wait_s(0.3); [pw display];
        int stale = 0, seen = 0;
        for (NSInteger r = 0; r < 6; r++) {
            NSTableRowView *v = [pt rowViewAtRow:r makeIfNecessary:NO];
            if (!v) continue;
            seen++;
            if (![[v backgroundColor] isEqual:[pt backgroundColor]]) stale++;
        }
        snprintf(lab, sizeof lab, "plain view-based rows, %s: each row's background its table's (%d of %d stale)", way, stale, seen);
        expect(lab, seen > 0 && stale == 0);
        [pt setDelegate:nil]; [pt setDataSource:nil];
        [pw close];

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

/* An app-modal alert open across the switch, as TextEdit's "cannot be
   opened": NSDocumentController presents it from a main-queue block, so
   the alert's modal loop runs inside that block and the main queue is
   held until it is dismissed. The switch arrives as it does from the
   darkmode tool, the user's mode set and the notifications posted
   (dm_set_mode). Made in one mode (the switch to `to`, if `to` >= 0, half
   a second in), grabbed a second later, then dismissed; the timers run in
   the modal loop's mode, not off the held queue. */
static int (*g_setmode)(int);
static void after_s(double s, void (^b)(void)) {
    CFRunLoopTimerRef t = CFRunLoopTimerCreateWithHandler(NULL, CFAbsoluteTimeGetCurrent() + s, 0, 0, 0,
                                                          ^(CFRunLoopTimerRef x) { (void)x; b(); });
    CFRunLoopAddTimer(CFRunLoopGetMain(), t, kCFRunLoopCommonModes);
    CFRelease(t);
}
static NSBitmapImageRep *alert_grab(int made_dark, int to) {
    g_setmode(made_dark); set_mode(made_dark); wait_s(0.3);
    NSAlert *a = [[NSAlert alloc] init];
    [a setMessageText:@"The document could not be opened."];
    [a setInformativeText:@"TextEdit cannot open files in the folder format."];
    [[a addButtonWithTitle:@"OK"] setKeyEquivalent:@""];   /* a default button pulses: no two grabs alike */
    __block NSBitmapImageRep *g = nil;
    __block BOOL done = NO;
    __block int tries = 0;
    __block void (^grab)(void) = nil;
    grab = ^{   /* an alert not yet on screen grabs 1x1 */
        g = it_grab([a window]);
        if ((!g || [g pixelsWide] < 10) && ++tries < 20) { after_s(0.1, grab); return; }
        [NSApp abortModal];
    };
    dispatch_async(dispatch_get_main_queue(), ^{
        after_s(0.5, ^{
            if (to >= 0) g_setmode(to);
            after_s(1.0, grab);
        });
        [a runModal];
        [[a window] orderOut:nil];
        done = YES;
    });
    while (!done) wait_s(0.1);
    grab = nil;
    wait_s(0.3);   /* the posted switch, delivered late if it was held */
    return g;
}
/* a view that counts its draws */
@interface Counted : NSView @end
@implementation Counted { @public int draws; }
- (void)drawRect:(NSRect)r { (void)r; draws++; [[NSColor whiteColor] set]; NSRectFill([self bounds]); }
@end
/* the switch's notification with the mode unchanged: no window redrawn; with it changed, redrawn */
static void same_cases(void) {
    for (int dark = 1; dark >= 0; dark--) {
        NSWindow *w = window_at(g_frame, NSTitledWindowMask);
        Counted *v = [[Counted alloc] initWithFrame:[[w contentView] bounds]];
        [w setContentView:v];
        g_setmode(dark); wait_s(0.5);
        [w orderFront:nil]; [w display]; wait_s(0.3);
        int before = v->draws;
        notify_post("dev.mavergreen.darkmode.changed"); wait_s(0.5);
        char lab[120];
        snprintf(lab, sizeof lab, "%s, the notification again: nothing redrawn (draws %d -> %d)", dark ? "dark" : "light", before, v->draws);
        expect(lab, v->draws == before);
        g_setmode(!dark); wait_s(0.5);
        snprintf(lab, sizeof lab, "%s to %s by the notification: redrawn", dark ? "dark" : "light", dark ? "light" : "dark");
        expect(lab, v->draws > before);
        [w orderOut:nil];
    }
    g_setmode(0); wait_s(0.3);
}
static void modal_cases(void) {
    for (int to_dark = 1; to_dark >= 0; to_dark--) {
        NSBitmapImageRep *l = alert_grab(to_dark, -1), *w = alert_grab(!to_dark, to_dark);
        double d = l && w ? diff(l, w) : 1;
        const char *save = getenv("IT_SAVE");
        if (save) for (int i = 0; i < 2; i++) {
            NSBitmapImageRep *r = i ? w : l;
            if (r) [[r representationUsingType:NSPNGFileType properties:@{}] writeToFile:[NSString stringWithFormat:@"%s/alert.%s.%s.png",
                     save, to_dark ? "to-dark" : "to-light", i ? "switched" : "launched"] atomically:YES];
        }
        char lab[120];
        snprintf(lab, sizeof lab, "alert, open across the switch, %s: %.4f", to_dark ? "to-dark" : "to-light", d);
        expect(lab, d <= NOISE);
    }
}

/* A switch with 20 windows open: its own work (the payload's, the menu
   bar's redraw included), the slowest of all, and the drawing it leaves
   for the run loop against the floor, the same windows simply drawn again
   in the mode switched to, in milliseconds. Drawing and floor are each the
   fastest of three rounds (the run least disturbed by the rest of the
   system), and of the two ways, the one nearer its ceiling is reported.
   The floor marks every view dirty before it draws: 10.9 layer-backs scroll
   views itself (responsive scrolling), and -[NSWindow display] leaves a
   layer's contents as they were, so it would not draw the table again,
   which a switch must. */
static void dirty_all(NSView *v) { [v setNeedsDisplay:YES]; for (NSView *s in [v subviews]) dirty_all(s); }
typedef struct { double set, draw, floor; } timing;
static timing switch_ms(void) {
    NSMutableArray *ws = [NSMutableArray array];
    set_mode(1); wait_s(0.3); set_mode(0); wait_s(0.3);   /* a process's first switch pays its setup: not timed */
    for (int i = 0; i < 20; i++) {
        NSWindow *w = b_plain()[0];
        [w setFrameOrigin:NSMakePoint(40 + 10 * i, 60 + 10 * i)];
        [w orderFront:nil]; [ws addObject:w];
    }
    wait_s(1);
    timing t = { 0, 0, 0 };
    double draw[2] = { 1e9, 1e9 }, floor_[2] = { 1e9, 1e9 };
    for (int round = 0; round < 3; round++)
        for (int to_dark = 1; to_dark >= 0; to_dark--) {
            NSDate *t0 = [NSDate date];
            set_mode(to_dark);
            double set = -[t0 timeIntervalSinceNow] * 1000;
            for (NSWindow *w in ws) [w displayIfNeeded];
            double d = -[t0 timeIntervalSinceNow] * 1000 - set;
            if (set > t.set) t.set = set;
            if (d < draw[to_dark]) draw[to_dark] = d;
            wait_s(0.3);
            t0 = [NSDate date];
            for (NSWindow *w in ws) dirty_all([[w contentView] superview]);
            for (NSWindow *w in ws) [w displayIfNeeded];
            double f = -[t0 timeIntervalSinceNow] * 1000;
            if (f < floor_[to_dark]) floor_[to_dark] = f;
            wait_s(0.3);
        }
    int worse = draw[1] - (floor_[1] * 1.25 + 10) > draw[0] - (floor_[0] * 1.25 + 10);
    t.draw = draw[worse]; t.floor = floor_[worse];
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
    g_setmode = dlsym(h, "dm_set_mode");
    if (!g_act || !g_deact || !g_setmode) { printf("missing payload symbols\nITSWITCH FAIL\n"); return 1; }
    [NSApp finishLaunching];
    [NSApp activateIgnoringOtherApps:YES];
    wait_s(0.5);
    const char *only = getenv("IT_CASE");
    /* first, in a process no other case has left windows in: the windows
       the other cases leave ordered out (layer-backed ones above all) are
       redrawn by every switch, a cost the plain redraw it is held to never pays */
    if (!only || !strcmp(only, "time")) {
        timing t = switch_ms();
        printf("refresh %.0f (switch %.0f, its drawing %.0f; a plain redraw %.0f)\n", t.set + t.draw, t.set, t.draw, t.floor);
        char lab[120];
        snprintf(lab, sizeof lab, "20 windows: the switch itself takes %.0f ms, under 100", t.set);
        expect(lab, t.set < 100);
        snprintf(lab, sizeof lab, "20 windows: its drawing %.0f ms, within a plain redraw's %.0f x1.25 + 10", t.draw, t.floor);
        expect(lab, t.draw <= t.floor * 1.25 + 10);
    }
    /* next, before the cases below: after them (the "hidden app" case among
       them) this process comes to its first alert hidden, and stays so until
       that alert's modal loop ends */
    if (!only || !strcmp(only, "modal")) { modal_cases(); g_setmode(0); wait_s(0.3); }
    for (size_t i = 0; i < sizeof g_cases / sizeof g_cases[0]; i++) {
        if (only && strcmp(only, g_cases[i].name)) continue;
        run(&g_cases[i], 1);
        run(&g_cases[i], 0);
        if (g_cases[i].build == b_layers)
            expect("an image the app set on its own sublayer survives the switches", g_pic.contents == g_pic_image);
    }
    if (!only || !strcmp(only, "state")) state_cases();
    if (!only || !strcmp(only, "same")) same_cases();
    /* a case asked for by a name no case has ran nothing: that is a failure, not a pass */
    int known = !only || !strcmp(only, "time") || !strcmp(only, "modal") || !strcmp(only, "state") || !strcmp(only, "same");
    for (size_t i = 0; only && !known && i < sizeof g_cases / sizeof g_cases[0]; i++) known = !strcmp(only, g_cases[i].name);
    if (!known) { printf("IT_CASE=%s: no such case\n", only); g_fail = 1; }
    g_deact();
} printf("%s\n", g_fail ? "ITSWITCH FAIL" : "ITSWITCH OK"); return g_fail; }
