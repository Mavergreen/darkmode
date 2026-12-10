#import <Cocoa/Cocoa.h>
#include <dlfcn.h>

/* Integration test: status items on screen (dm.statusitems.v1), the payload
   loaded into this test app, which counts as a status process (DM_FIXES_APP
   is Notification Center's id) and is in front, with dm.menubar.v2 on.
   Last line: ITSTATUSITEMS OK / ITSTATUSITEMS FAIL.
   Usage: it_statusitems [dylib]
          it_statusitems --sui   (no payload) one line per on-screen status-bar
             window of SystemUIServer or Notification Center:
             "window <owner> <id> black <pixels darker than 0.06> bright <brightest> darkest <darkest>"
             (0.06: darker than the dark bar, so only a black glyph's pixels) */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static void spin(double s) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }

typedef struct { long dark, black; double bright, darkest, chroma; long vivid; } measure;
/* a screen rect in CG's top-left coordinates */
static measure grab(CGRect r) {
    measure m = { -1, -1, -1, -1, -1, -1 };
    CGImageRef img = CGWindowListCreateImage(r, kCGWindowListOptionOnScreenOnly, kCGNullWindowID, kCGWindowImageDefault);
    if (!img) return m;
    NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithCGImage:img] autorelease];
    CGImageRelease(img);
    m.dark = 0; m.black = 0; m.bright = 0; m.darkest = 1; m.vivid = 0; double chroma = 0; long n = 0;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) for (NSInteger x = 0; x < rep.pixelsWide; x++) {
        NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        CGFloat r0 = [c redComponent], g0 = [c greenComponent], b0 = [c blueComponent];
        CGFloat v = 0.30 * r0 + 0.59 * g0 + 0.11 * b0;
        if (v < 0.15) m.dark++;
        if (v < 0.06) m.black++;   /* a black glyph's pixels: darker than the dark bar itself */
        if (v > m.bright) m.bright = v;
        if (v < m.darkest) m.darkest = v;
        CGFloat ch = MAX(MAX(r0, g0), b0) - MIN(MIN(r0, g0), b0);
        if (ch > 0.4) m.vivid++;   /* a colour's own pixels, whatever the bar behind */
        chroma += ch; n++;
    }
    m.chroma = n ? chroma / n : 0;
    return m;
}
static CGRect cg_rect(NSRect f) {
    CGFloat h = NSMaxY([[[NSScreen screens] objectAtIndex:0] frame]);
    return CGRectMake(f.origin.x, h - NSMaxY(f), f.size.width, f.size.height);
}
/* a window's bounds as the window server has them (a status-bar window's
   -frame is not where it is on screen) */
static CGRect server_rect(NSWindow *w) {
    CGRect r = CGRectNull;
    CFArrayRef l = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)[w windowNumber]);
    if (l && CFArrayGetCount(l))
        CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)[(NSDictionary *)CFArrayGetValueAtIndex(l, 0) objectForKey:(id)kCGWindowBounds], &r);
    if (l) CFRelease(l);
    return r;
}
static NSWindow *item_window(NSStatusItem *i) { return [i performSelector:@selector(_window)]; }
static measure grab_item(NSStatusItem *i) {
    NSWindow *w = item_window(i);
    [[[w contentView] superview] setNeedsDisplay:YES];
    [w display];
    spin(0.3);
    return grab(server_rect(w));
}
static NSButton *item_button(NSStatusItem *i) {
    for (NSView *v in [[item_window(i) contentView] subviews]) if ([v isKindOfClass:[NSButton class]]) return (NSButton *)v;
    NSView *cv = [item_window(i) contentView];
    return [cv isKindOfClass:[NSButton class]] ? (NSButton *)cv : nil;
}

@interface ITBlackText : NSView @end
@implementation ITBlackText
- (void)drawRect:(NSRect)r {
    (void)r;
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    CGColorRef black = CGColorCreateGenericGray(0, 1);
    CGContextSetFillColorWithColor(c, black);
    CGColorRelease(black);
    CGContextFillRect(c, CGRectMake(10, 10, 40, 20));
    /* a black glyph image and a black stroke: outside a status window, their own */
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef g = CGBitmapContextCreate(NULL, 16, 16, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(g, 0, 0, 0, 1);
    CGContextFillRect(g, CGRectMake(0, 0, 16, 16));
    CGImageRef img = CGBitmapContextCreateImage(g);
    CGContextRelease(g);
    CGContextDrawImage(c, CGRectMake(60, 10, 20, 20), img);
    CGImageRelease(img);
    [[NSColor blackColor] setStroke];
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p setLineWidth:6];
    [p moveToPoint:NSMakePoint(100, 20)]; [p lineToPoint:NSMakePoint(130, 20)];
    [p stroke];
}
@end

/* a status item's own view stroking black hands, as Time Machine's does */
@interface ITHands : NSView @end
@implementation ITHands
- (void)drawRect:(NSRect)r {
    (void)r;
    [[NSColor blackColor] setStroke];
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p setLineWidth:2];
    [p moveToPoint:NSMakePoint(4, 11)]; [p lineToPoint:NSMakePoint(18, 11)];
    [p moveToPoint:NSMakePoint(11, 4)]; [p lineToPoint:NSMakePoint(11, 18)];
    [p stroke];
}
@end

static int sui(void) {
    NSArray *l = [(NSArray *)CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID) autorelease];
    for (NSDictionary *w in l) {
        NSString *owner = w[(id)kCGWindowOwnerName];
        if (!([owner isEqual:@"SystemUIServer"] || [owner isEqual:@"Notification Center"]) || [w[(id)kCGWindowLayer] intValue] != 25) continue;
        CGRect r; CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r);
        if (r.size.width > 200) continue;   /* a bar-wide window: no status item of its own */
        measure m = grab(r);
        const char *save = getenv("IT_SAVE");
        if (save && *save) {
            CGImageRef img = CGWindowListCreateImage(r, kCGWindowListOptionOnScreenOnly, kCGNullWindowID, kCGWindowImageDefault);
            NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithCGImage:img] autorelease];
            CGImageRelease(img);
            [[rep representationUsingType:NSPNGFileType properties:@{}] writeToFile:
                [NSString stringWithFormat:@"%s/%d.png", save, [w[(id)kCGWindowNumber] intValue]] atomically:YES];
        }
        printf("window %s %d black %ld bright %.3f darkest %.3f\n", [[owner stringByReplacingOccurrencesOfString:@" " withString:@"_"] UTF8String],
               [w[(id)kCGWindowNumber] intValue], m.black, m.bright, m.darkest);
    }
    return 0;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc > 1 && !strcmp(argv[1], "--sui")) return sui();
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    NSString *p = @"/tmp/it_statusitems.plist";
    [@{} writeToFile:p atomically:YES];   /* no off key: every system fix on */
    setenv("DM_FIXES_PLIST", [p fileSystemRepresentation], 1);
    setenv("DM_FIXES_APP", "com.apple.notificationcenterui", 1);

    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nITSTATUSITEMS FAIL\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    if (!act || !deact) { puts("missing payload symbols\nITSTATUSITEMS FAIL"); return 1; }

    NSStatusBar *bar = [NSStatusBar systemStatusBar];
    NSStatusItem *tmpl = [[bar statusItemWithLength:NSVariableStatusItemLength] retain];
    NSImage *gear = [NSImage imageNamed:NSImageNameActionTemplate]; [gear setTemplate:YES];
    [tmpl setImage:gear]; [tmpl setHighlightMode:YES];
    NSStatusItem *title = [[bar statusItemWithLength:NSVariableStatusItemLength] retain];
    [title setTitle:@"TXT"]; [title setHighlightMode:YES];
    NSStatusItem *colour = [[bar statusItemWithLength:NSVariableStatusItemLength] retain];
    NSImage *red = [[[NSImage alloc] initWithSize:NSMakeSize(16, 16)] autorelease];
    [red lockFocus]; [[NSColor colorWithDeviceRed:0.9 green:0.1 blue:0.15 alpha:1] set]; NSRectFill(NSMakeRect(0, 0, 16, 16)); [red unlockFocus];
    [colour setImage:red];
    NSStatusItem *accent = [[bar statusItemWithLength:NSVariableStatusItemLength] retain];
    NSImage *ac = [[[NSImage alloc] initWithSize:NSMakeSize(16, 16)] autorelease];
    [ac lockFocus];
    [[NSColor colorWithDeviceWhite:0.02 alpha:1] set]; [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1, 1, 14, 14)] fill];
    [[NSColor colorWithDeviceRed:0.9 green:0.1 blue:0.1 alpha:1] set]; NSRectFill(NSMakeRect(10, 10, 4, 4));
    [ac unlockFocus];
    [accent setImage:ac];
    NSStatusItem *hands = [[bar statusItemWithLength:22] retain];
    [hands setView:[[[ITHands alloc] initWithFrame:NSMakeRect(0, 0, 22, 22)] autorelease]];
    NSWindow *plain = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 140, 40) styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
    [plain setContentView:[[[ITBlackText alloc] initWithFrame:NSMakeRect(0, 0, 140, 40)] autorelease]];
    [plain orderFront:nil];
    [NSApp finishLaunching];
    [NSApp activateIgnoringOtherApps:YES];
    spin(1.0);

    deact(); spin(0.5);
    measure lt = grab_item(tmpl), ltt = grab_item(title), lc = grab_item(colour);
    printf("  light: template dark %ld bright %.3f, title dark %ld, colour chroma %.3f\n", lt.dark, lt.bright, ltt.dark, lc.chroma);
    expect("light: a template item is stock (black)", lt.dark > 0);
    expect("light: a title item is stock (black)", ltt.dark > 0);

    act(); spin(0.8);
    measure t = grab_item(tmpl), tt = grab_item(title), c = grab_item(colour), hd = grab_item(hands);
    [plain display]; spin(0.2);
    measure pl = grab(cg_rect(NSMakeRect(210, 210, 40, 20)));
    measure pi = grab(cg_rect(NSMakeRect(262, 212, 16, 16))), ps = grab(cg_rect(NSMakeRect(302, 218, 26, 4)));
    measure acc = grab_item(accent);
    printf("  dark:  template dark %ld bright %.3f, title dark %ld bright %.3f, colour chroma %.3f, plain dark %ld\n",
           t.dark, t.bright, tt.dark, tt.bright, c.chroma, pl.dark);
    expect("dark: a template item is white", t.dark == 0 && t.bright > 0.85);
    expect("dark: a title item is white", tt.dark == 0 && tt.bright > 0.85);
    printf("  dark:  hands black %ld bright %.3f\n", hd.black, hd.bright);
    expect("dark: a stroked item (Time Machine's hands) is light", hd.black == 0 && hd.bright > 0.85);
    expect("a colour status item keeps its colour", c.chroma > 0.3 && lc.chroma > 0.3);
    expect("black text outside a status window stays black", pl.dark > 0);
    printf("  dark:  outside image black %ld, outside stroke black %ld, accent icon black %ld chroma %.3f vivid %ld\n", pi.black, ps.black, acc.black, acc.chroma, acc.vivid);
    expect("a black image outside a status window stays black", pi.black > 0 && pi.bright < 0.15);
    expect("a black stroke outside a status window stays black", ps.black > 0 && ps.bright < 0.15);
    /* its 4x4 red accent, counted, not averaged over the grab: on a translucent
       bar the mean took in the desktop's tint, an opaque bar (no Quartz
       Extreme) has none */
    expect("a dark icon with a colour accent keeps its own", acc.black > 0 && acc.vivid >= 8);

    NSButton *b = item_button(title);
    [b highlight:YES]; spin(0.3);
    measure hi = grab(server_rect(item_window(title)));
    [b highlight:NO];
    printf("  dark, highlighted title: chroma %.3f bright %.3f\n", hi.chroma, hi.bright);
    expect("a highlighted item: white on the selection blue", b && hi.chroma > 0.3 && hi.bright > 0.85);

    deact(); spin(0.8);
    lt = grab_item(tmpl);
    expect("switch to light: stock again", lt.dark > 0);
    act(); spin(0.8);
    t = grab_item(tmpl);
    expect("switch to dark again: white", t.dark == 0 && t.bright > 0.85);
    deact(); spin(0.5);
    [bar removeStatusItem:tmpl]; [bar removeStatusItem:title]; [bar removeStatusItem:colour]; [bar removeStatusItem:accent]; [bar removeStatusItem:hands];
    [plain close];
    unlink([p fileSystemRepresentation]);
}
    puts(g_fail ? "ITSTATUSITEMS FAIL" : "ITSTATUSITEMS OK");
    return g_fail;
}
