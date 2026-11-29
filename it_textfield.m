#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <objc/message.h>

/* Headless test: stock NSTextField styles under the real payload (dlopen'd
   darkmode.dylib, driven through its exported dm_activate/dm_deactivate).
   Two panels: fields created before activation (every open app) and after.
   Each field: dark interior, light text (dimmer for disabled/placeholder),
   and an exact light restore. Last line: TEXTFIELD OK / TEXTFIELD FAIL. */

static int g_fail = 0;
static void expect(NSString *label, int ok) {
    printf("%-60s %s\n", label.UTF8String, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static int (*p_is_active)(void);

/* stands in for the window background: native light grey, our dark surface */
/* draws a token pill narrower than it is tall, through the real cell */
@interface DSNarrowToken : NSView @end
@implementation DSNarrowToken
- (void)drawRect:(NSRect)r {
    id cell = [[NSClassFromString(@"NSTokenAttachmentCell") alloc] initTextCell:@"x"];
    ((void (*)(id, SEL, NSRect, NSView *))objc_msgSend)(cell, NSSelectorFromString(@"drawTokenWithFrame:inView:"), NSMakeRect(2, 2, 6, 16), self);
}
@end

@interface DSSurface : NSView @end
@implementation DSSurface
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)r {
    if (p_is_active && p_is_active()) [[NSColor colorWithDeviceRed:0.16 green:0.16 blue:0.17 alpha:1] set];
    else [[NSColor colorWithDeviceWhite:0.93 alpha:1] set];
    NSRectFill(r);
}
@end

static NSArray *kinds(void) {
    return @[@"bezeled", @"placeholder", @"rounded", @"non-editable", @"disabled", @"label-bg", @"combo",
             @"secure", @"search", @"token", @"nib-white", @"nib-black", @"label-white"];
}
static const CGFloat W = 520, H = 420, FX = 190, FW = 300;
static CGFloat row_y(NSUInteger i) { return 10 + 30 * i; }

static NSView *panel(void) {
    DSSurface *v = [[DSSurface alloc] initWithFrame:NSMakeRect(0, 0, W, H)];
    [kinds() enumerateObjectsUsingBlock:^(NSString *k, NSUInteger i, BOOL *stop) {
        NSRect r = NSMakeRect(FX, row_y(i), FW, 22);
        NSTextField *f = [k isEqual:@"combo"]  ? [[NSComboBox alloc] initWithFrame:NSInsetRect(r, 0, -2)]
                       : [k isEqual:@"secure"] ? [[NSSecureTextField alloc] initWithFrame:r]
                       : [k isEqual:@"search"] ? [[NSSearchField alloc] initWithFrame:r]
                       : [k isEqual:@"token"]  ? [[NSTokenField alloc] initWithFrame:r]
                                               : [[NSTextField alloc] initWithFrame:r];
        f.stringValue = @"Some field text";
        f.font = [NSFont systemFontOfSize:13];
        if ([k isEqual:@"placeholder"]) { f.stringValue = @""; [f.cell setPlaceholderString:@"Placeholder text"]; }
        if ([k isEqual:@"rounded"]) f.bezelStyle = NSTextFieldRoundedBezel;
        if ([k isEqual:@"non-editable"]) { f.editable = NO; f.selectable = YES; }
        if ([k isEqual:@"disabled"]) f.enabled = NO;
        if ([k isEqual:@"label-bg"]) { f.bezeled = NO; f.editable = NO; f.drawsBackground = YES; }
        /* a nib that archived the field's white as a literal colour (Keychain
           Access's item window), with system or with literal black text */
        if ([k hasPrefix:@"nib-"]) f.backgroundColor = [NSColor colorWithCalibratedWhite:1 alpha:1];
        if ([k isEqual:@"nib-black"]) f.textColor = [NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:1];
        /* a borderless label on its own white, set in code for font smoothing,
           with code's dark grey text (Calendar's weekday names and dates) */
        if ([k isEqual:@"label-white"]) {
            f.bezeled = NO; f.editable = NO; f.drawsBackground = YES;
            f.backgroundColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
            f.textColor = [NSColor colorWithSRGBRed:0.2 green:0.2 blue:0.2 alpha:1];
        }
        [v addSubview:f];
    }];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSBorderlessWindowMask
                                                backing:NSBackingStoreBuffered defer:NO];
    [w setContentView:v];
    return v;
}
static NSBitmapImageRep *render(NSView *v) {
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    return r;
}
static CGFloat lum_at(NSBitmapImageRep *r, CGFloat x, CGFloat y) {   /* points, top-left */
    CGFloat k = r.pixelsWide / W;
    NSColor *c = [[r colorAtX:(NSInteger)(x * k) y:(NSInteger)(y * k)] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
    return (c.redComponent + c.greenComponent + c.blueComponent) / 3;
}
static CGFloat brightest(NSBitmapImageRep *r, NSRect rc) {
    CGFloat k = r.pixelsWide / W, m = 0;
    for (NSInteger y = (NSInteger)(NSMinY(rc) * k); y < (NSInteger)(NSMaxY(rc) * k); y++)
        for (NSInteger x = (NSInteger)(NSMinX(rc) * k); x < (NSInteger)(NSMaxX(rc) * k); x++) {
            NSColor *c = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat l = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            if (l > m) m = l;
        }
    return m;
}
/* leftmost column (points from FX) in rc whose pixel differs from `bg` by > 0.3 */
static CGFloat leftmost_ink(NSBitmapImageRep *r, NSRect rc, CGFloat bg) {
    CGFloat k = r.pixelsWide / W;
    for (NSInteger x = (NSInteger)(NSMinX(rc) * k); x < (NSInteger)(NSMaxX(rc) * k); x++)
        for (NSInteger y = (NSInteger)(NSMinY(rc) * k); y < (NSInteger)(NSMaxY(rc) * k); y++) {
            NSColor *c = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            if (fabs((c.redComponent + c.greenComponent + c.blueComponent) / 3 - bg) > 0.3) return x / k - FX;
        }
    return -1;
}
static CGFloat darkest(NSBitmapImageRep *r, NSRect rc) {
    CGFloat k = r.pixelsWide / W, m = 1;
    for (NSInteger y = (NSInteger)(NSMinY(rc) * k); y < (NSInteger)(NSMaxY(rc) * k); y++)
        for (NSInteger x = (NSInteger)(NSMinX(rc) * k); x < (NSInteger)(NSMaxX(rc) * k); x++) {
            NSColor *c = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat l = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            if (l < m) m = l;
        }
    return m;
}
static NSBitmapImageRep *g_light0;   /* inactive baseline of the "before" panel */

static BOOL same(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    return a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh &&
           memcmp(a.bitmapData, b.bitmapData, (size_t)(a.bytesPerRow * a.pixelsHigh)) == 0;
}
static void check_panel(NSString *which, NSBitmapImageRep *r) {
    [kinds() enumerateObjectsUsingBlock:^(NSString *k, NSUInteger i, BOOL *stop) {
        CGFloat y = row_y(i);
        CGFloat interior = lum_at(r, FX + 230, y + 11);
        CGFloat text = brightest(r, NSMakeRect(FX + 4, y + 4, 100, 14));
        BOOL dim = [k isEqual:@"disabled"] || [k isEqual:@"placeholder"];
        printf("  %-7s %-13s interior %.2f  brightest text %.2f\n", which.UTF8String, k.UTF8String, interior, text);
        expect([NSString stringWithFormat:@"%@ %@: interior dark", which, k], interior < 0.3);
        if ([k isEqual:@"search"]) {
            /* native: magnifier visible at the left, text starts where it does in light */
            CGFloat ink = brightest(r, NSMakeRect(FX + 3, y + 4, 14, 14));
            CGFloat l0 = leftmost_ink(g_light0, NSMakeRect(FX + 20, y + 6, 60, 10), lum_at(g_light0, FX + 230, y + 11));
            CGFloat l1 = leftmost_ink(r, NSMakeRect(FX + 20, y + 6, 60, 10), interior);
            printf("          magnifier brightest %.2f; text starts at %.1f (light %.1f)\n", ink, l1, l0);
            expect([NSString stringWithFormat:@"%@ search: magnifier visible", which], ink > interior + 0.25);
            expect([NSString stringWithFormat:@"%@ search: text not clipped", which], l1 >= 0 && fabs(l1 - l0) < 1.5);
        }
        if ([k isEqual:@"token"]) {
            /* native: dark pill, light text */
            CGFloat pill = darkest(r, NSMakeRect(FX + 14, y + 8, 46, 6));
            printf("          token: darkest %.2f brightest %.2f\n", pill, text);
            expect([NSString stringWithFormat:@"%@ token: dark pill", which], pill < 0.45);
        }
        if (dim) expect([NSString stringWithFormat:@"%@ %@: text dimmed but visible", which, k], text > 0.25 && text < 0.65);
        else     expect([NSString stringWithFormat:@"%@ %@: text light", which, k], text > 0.7);
    }];
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nTEXTFIELD FAIL\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    p_is_active = dlsym(h, "ds_is_active");
    if (!act || !deact || !p_is_active) { printf("missing payload symbols\nTEXTFIELD FAIL\n"); return 1; }
    deact();   /* the constructor follows the machine's mode file; start light */

    NSView *before = panel();
    NSBitmapImageRep *light0 = render(before);
    g_light0 = light0;
    act();
    NSView *after = panel();
    NSBitmapImageRep *db = render(before), *da = render(after);
    if (getenv("IT_DUMP")) {
        [[db representationUsingType:NSPNGFileType properties:@{}] writeToFile:@"/tmp/itf-dark-before.png" atomically:YES];
        [[da representationUsingType:NSPNGFileType properties:@{}] writeToFile:@"/tmp/itf-dark-after.png" atomically:YES];
    }
    check_panel(@"before", db);
    check_panel(@"after", da);
    /* table header bar (listheader): dark bar, light header text, as native */
    { NSRect tf = NSMakeRect(0, 0, W, 120);
      NSScrollView *sv = [[NSScrollView alloc] initWithFrame:tf];
      NSTableView *tv = [[NSTableView alloc] initWithFrame:tf];
      NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"c"];
      [c.headerCell setStringValue:@"Service"]; c.width = 300;
      [tv addTableColumn:c];
      /* sorted the standard way: AppKit draws the sort indicator itself */
      c.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:@"c" ascending:YES];
      tv.sortDescriptors = @[c.sortDescriptorPrototype];
      sv.documentView = tv; sv.hasVerticalScroller = YES;
      NSWindow *tw = [[NSWindow alloc] initWithContentRect:tf styleMask:NSBorderlessWindowMask
                                                  backing:NSBackingStoreBuffered defer:NO];
      [tw setContentView:sv];
      NSView *hv = tv.headerView;
      NSBitmapImageRep *hr = [hv bitmapImageRepForCachingDisplayInRect:hv.bounds];
      [hv cacheDisplayInRect:hv.bounds toBitmapImageRep:hr];
      CGFloat k = hr.pixelsWide / NSWidth(hv.bounds), bar = 1, txt = 0;
      for (NSInteger y = 0; y < hr.pixelsHigh; y++) for (NSInteger x = 0; x < (NSInteger)(200 * k); x++) {
          NSColor *p = [[hr colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
          CGFloat l = (p.redComponent + p.greenComponent + p.blueComponent) / 3;
          if (l > txt) txt = l;
      }
      NSColor *bp = [[hr colorAtX:(NSInteger)(250 * k) y:hr.pixelsHigh / 2] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
      bar = (bp.redComponent + bp.greenComponent + bp.blueComponent) / 3;
      printf("  table header: bar %.2f, brightest %.2f\n", bar, txt);
      expect(@"table header: bar dark", bar < 0.3);
      expect(@"table header: text light", txt > 0.7);
      /* sort arrow: light on the dark bar (native), measured in its own rect */
      NSRect hdr0 = [tv.headerView headerRectOfColumn:0];
      NSRect ar = [(NSTableHeaderCell *)c.headerCell sortIndicatorRectForBounds:hdr0];
      if (!tv.headerView.isFlipped) ar.origin.y = NSHeight(hv.bounds) - NSMaxY(ar);
      CGFloat amax = 0;
      for (NSInteger y = (NSInteger)(NSMinY(ar) * k); y < (NSInteger)(NSMaxY(ar) * k); y++)
          for (NSInteger x = (NSInteger)(NSMinX(ar) * k); x < (NSInteger)(NSMaxX(ar) * k); x++) {
              NSColor *p = [[hr colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
              CGFloat l = (p.redComponent + p.greenComponent + p.blueComponent) / 3;
              if (l > amax) amax = l;
          }
      printf("  table header: sort-arrow rect %.0f,%.0f %.0fx%.0f brightest %.2f (bar %.2f)\n",
             ar.origin.x, ar.origin.y, ar.size.width, ar.size.height, amax, bar);
      expect(@"table header: sort arrow light on the dark bar", amax > bar + 0.35); }

    /* print while dark: fields and headers print as in light (no dark paint) */
    { NSData *pdf = [before dataWithPDFInsideRect:before.bounds];
      NSPDFImageRep *pr = [NSPDFImageRep imageRepWithData:pdf];
      NSBitmapImageRep *pb = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)W
          pixelsHigh:(NSInteger)H bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
          colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
      [NSGraphicsContext saveGraphicsState];
      [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:pb]];
      [[NSColor whiteColor] set]; NSRectFill(NSMakeRect(0, 0, W, H));
      [pr drawInRect:NSMakeRect(0, 0, W, H)];
      [NSGraphicsContext restoreGraphicsState];
      CGFloat in0 = lum_at(pb, FX + 230, row_y(0) + 11);
      printf("  print: bezeled field interior %.2f\n", in0);
      expect(@"print: bezeled field interior stays light", in0 > 0.8); }

    /* a narrow token pill (narrower than tall) must not crash CoreGraphics */
    { DSNarrowToken *nt = [[DSNarrowToken alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
      NSWindow *nw = [[NSWindow alloc] initWithContentRect:nt.frame styleMask:NSBorderlessWindowMask
                                                  backing:NSBackingStoreBuffered defer:NO];
      [nw setContentView:nt];
      render(nt);
      expect(@"token: narrow pill drawn without crashing", 1); }

    deact();
    expect(@"restore: light render identical to baseline", same(light0, render(before)));

    printf("%s\n", g_fail ? "TEXTFIELD FAIL" : "TEXTFIELD OK");
    return g_fail;
}}
