#import <Cocoa/Cocoa.h>
#include "ds_syscolor.h"
#include "ds_listbg.h"
#include "ds_paint.h"
#include <objc/runtime.h>

/* Headless test for ds_syscolor: System dynamic colours fetched BEFORE
   activation resolve dark while active and drawing to screen, native when
   converted outside drawing or printed, native again after deactivation.
   Last line: SYSCOLOR OK / SYSCOLOR FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static CGFloat lum(NSColor *c) { c = [c colorUsingColorSpaceName:NSDeviceRGBColorSpace];
    return (c.redComponent + c.greenComponent + c.blueComponent) / 3; }

typedef void (^draw_fn)(NSRect);
@interface DSBlockView : NSView @property (copy) draw_fn fn; @end
@implementation DSBlockView - (void)drawRect:(NSRect)r { if (self.fn) self.fn(self.bounds); } @end

static NSBitmapImageRep *render(NSView *v) {
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    return r;
}
static NSColor *mid(NSBitmapImageRep *r) { return [r colorAtX:r.pixelsWide / 2 y:r.pixelsHigh / 2]; }
static BOOL same(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    return a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh &&
           memcmp(a.bitmapData, b.bitmapData, (size_t)(a.bytesPerRow * a.pixelsHigh)) == 0;
}
@interface DSRows : NSObject <NSTableViewDataSource> @end
@implementation DSRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return 5; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { (void)t; (void)c; (void)r; return @""; }
@end
static DSRows *g_rows;

/* A striped table (Activity Monitor, Console, Keychain Access): luminance at
   the middle of row 0 and row 1, rendered as the app would draw it. */
static void stripes(CGFloat *row0, CGFloat *row1) {
    NSTableView *t = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 120, 100)];
    [t addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"c"]];
    t.usesAlternatingRowBackgroundColors = YES;
    t.rowHeight = 20; t.intercellSpacing = NSMakeSize(0, 0);
    t.headerView = nil;
    if (!g_rows) g_rows = [DSRows new];
    t.dataSource = g_rows; [t reloadData];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:t.frame];
    sv.documentView = t;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:t.frame styleMask:NSBorderlessWindowMask
                                                backing:NSBackingStoreBuffered defer:NO];
    [w setContentView:sv];
    NSBitmapImageRep *r = render(sv);
    CGFloat k = r.pixelsWide / 120.0;
    NSInteger x = r.pixelsWide / 2;
    *row0 = lum([r colorAtX:x y:(NSInteger)(10 * k)]);
    *row1 = lum([r colorAtX:x y:(NSInteger)(30 * k)]);
}

static DSBlockView *fill_view(NSColor *c) {
    DSBlockView *v = [[DSBlockView alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
    v.fn = ^(NSRect b) { [c set]; NSRectFill(b); };
    NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSBorderlessWindowMask
                                                backing:NSBackingStoreBuffered defer:NO];
    [w setContentView:v];
    objc_setAssociatedObject(v, "win", w, OBJC_ASSOCIATION_RETAIN);
    return v;
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    ds_rgba t;
    expect("lookup: textBackgroundColor is 0.118 grey",
           ds_syscolor_lookup("textBackgroundColor", &t) && fabs(t.r - 0.118) < 0.001 && t.a == 1);
    expect("lookup: unknown name not found", !ds_syscolor_lookup("alternateSelectedControlColor", &t));
    expect("lookup: controlColor is Mojave's, white at 25%",
           ds_syscolor_lookup("controlColor", &t) && t.r == 1 && fabs(t.a - 0.247) < 0.001);

    NSColor *tbg = [NSColor textBackgroundColor], *tc = [NSColor textColor],
            *acc = [NSColor alternateSelectedControlColor], *dis = [NSColor disabledControlTextColor];
    DSBlockView *bgv = fill_view(tbg), *accv = fill_view(acc);
    NSBitmapImageRep *bg0 = render(bgv), *acc0 = render(accv);
    DSBlockView *refv = fill_view([NSColor colorWithDeviceRed:0.118 green:0.118 blue:0.118 alpha:1]);
    CGFloat want = lum(mid(render(refv)));

    ds_syscolor_install();
    ds_syscolor_install();   /* idempotent */
    ds_listbg_install();     /* the table's own background, as in the payload */
    ds_set_active(1);

    CGFloat got = lum(mid(render(bgv)));
    printf("  active textBackgroundColor fill = %.3f (reference 0.118 page = %.3f)\n", got, want);
    expect("active+screen: [tbg set] fills dark", fabs(got - want) < 0.01);

    __block CGFloat cgr = -1, conv = -1, fillL = -1, strokeA = -1, disA = -1;
    DSBlockView *probe = fill_view(nil);
    probe.fn = ^(NSRect b) {
        cgr  = CGColorGetComponents([tc CGColor])[0];
        conv = [tc colorUsingColorSpaceName:NSDeviceRGBColorSpace].redComponent;
        disA = [dis alphaComponent];
        [tc setFill]; NSRectFill(NSMakeRect(0, 0, 20, 40));
        [tc setStroke]; strokeA = 1;
        (void)b;
    };
    NSBitmapImageRep *pr = render(probe);
    fillL = lum([pr colorAtX:2 y:pr.pixelsHigh / 2]);
    printf("  while drawing: CGColor r=%.2f converted r=%.2f setFill lum=%.2f disabled alpha=%.3f\n", cgr, conv, fillL, disA);
    expect("active+screen: textColor CGColor is light", cgr > 0.8);
    expect("active+screen: textColor conversion is light", conv > 0.8);
    expect("active+screen: textColor setFill fills light", fillL > 0.8);
    expect("alpha: disabledControlTextColor alpha ~0.247 while drawing", fabs(disA - 0.247) < 0.01);
    (void)strokeA;

    CGFloat outside = [tc colorUsingColorSpaceName:NSDeviceRGBColorSpace].redComponent;
    expect("active, no drawing: conversion stays native", outside < 0.1);

    NSData *pdf = [bgv dataWithPDFInsideRect:bgv.bounds];
    NSPDFImageRep *pdfRep = [NSPDFImageRep imageRepWithData:pdf];
    NSBitmapImageRep *pp = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:40 pixelsHigh:40
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:pp]];
    [[NSColor magentaColor] set]; NSRectFill(NSMakeRect(0, 0, 40, 40));
    [pdfRep drawInRect:NSMakeRect(0, 0, 40, 40)];
    [NSGraphicsContext restoreGraphicsState];
    printf("  print: PDF fill lum = %.2f\n", lum([pp colorAtX:20 y:20]));
    expect("print: PDF fill stays light", lum([pp colorAtX:20 y:20]) > 0.9);

    expect("untouched: accent colour unchanged", same(acc0, render(accv)));

    { CGFloat r0, r1; stripes(&r0, &r1);
      printf("  striped table while dark: row0 %.3f row1 %.3f\n", r0, r1);
      expect("stripes: both rows dark while active", r0 < 0.25 && r1 < 0.25);
      expect("stripes: rows still told apart while active", fabs(r1 - r0) > 0.02); }

    /* saving while dark: an explicit system-colour attribute is archived as
       its native value (saves run outside drawing) */
    { NSAttributedString *as = [[NSAttributedString alloc] initWithString:@"x"
          attributes:@{NSForegroundColorAttributeName: tc, NSBackgroundColorAttributeName: tbg}];
      NSData *dark = [as RTFFromRange:NSMakeRange(0, 1) documentAttributes:@{}];
      ds_set_active(0);
      NSData *light = [as RTFFromRange:NSMakeRange(0, 1) documentAttributes:@{}];
      ds_set_active(1);
      expect("save: RTF written while dark identical to light", [dark isEqual:light]); }

    ds_set_active(0);
    expect("restore: inactive fill identical to baseline", same(bg0, render(bgv)));
    { CGFloat r0, r1; stripes(&r0, &r1);
      expect("stripes: light again when inactive", r0 > 0.9 && r1 > 0.9); }
    { NSArray *a = [NSColor controlAlternatingRowBackgroundColors];
      ds_set_active(1);
      expect("stripes: colours asked for outside drawing stay native",
             [[NSColor controlAlternatingRowBackgroundColors] isEqual:a]);
      ds_set_active(0); }
    printf("%s\n", g_fail ? "SYSCOLOR FAIL" : "SYSCOLOR OK");
    return g_fail;
}}
