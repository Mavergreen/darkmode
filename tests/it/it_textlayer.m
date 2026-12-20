#import <Cocoa/Cocoa.h>
#include "it_grab.h"
#include "it_fixes.h"
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <objc/runtime.h>

/* Integration test: a text field in a layer-backed window, as it appears on
   screen. On 10.9 such a field renders through a private NSTextLayer (text
   as a mask over colour layers), not the view's drawRect:, so what holds for
   cacheDisplayInRect: renders (it_textfield) need not hold on screen.
   Calendar's weekday names and dates: a borderless label on its own literal
   white, dark grey text; and its week headers: no background of their own,
   an attributed string in a literal dark grey. Captured from the window
   server.
   Last line: TEXTLAYER OK / TEXTLAYER FAIL. Usage: it_textlayer [dylib] */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
/* an app's own white surface, which dark mode does not touch */
@interface OwnWhite : NSView @end
@implementation OwnWhite
- (void)drawRect:(NSRect)r { [[NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1] set]; NSRectFill(r); }
@end

/* Calendar's CalUIFontSmoothedTextField ("Noon"): text smoothed against a
   colour it names, its layer's white */
static id smooth_white(id s, SEL c) { (void)s; (void)c; return [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1]; }

/* over a text field's text: how many pixels are light and neutral grey (a
   glyph's body), not the coloured fringe of text smoothed for another background */
static int light_neutral(NSWindow *w, NSTextField *f) {
    NSBitmapImageRep *r = it_grab(w);
    if (!r) { g_fail = 1; return -1; }
    CGFloat k = r.pixelsWide / NSWidth([[w contentView] bounds]);
    NSRect fr = [f convertRect:f.bounds toView:nil];
    int n = 0;
    for (NSInteger y = (NSInteger)(NSMinY(fr) * k); y < (NSInteger)(NSMaxY(fr) * k); y++)
        for (NSInteger x = (NSInteger)(NSMinX(fr) * k); x < (NSInteger)(NSMaxX(fr) * k); x++) {
            NSColor *c = [[r colorAtX:x y:r.pixelsHigh - 1 - y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat mx = MAX(c.redComponent, MAX(c.greenComponent, c.blueComponent));
            CGFloat mn = MIN(c.redComponent, MIN(c.greenComponent, c.blueComponent));
            if ((c.redComponent + c.greenComponent + c.blueComponent) / 3 > 0.6 && mx - mn < 0.12) n++;
        }
    return n;
}

static void settle(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; }

/* the brightest grey in a band of a view's left 100 points, from top to
   bottom points below its top edge */
static CGFloat band_max(NSWindow *w, NSView *v, CGFloat top, CGFloat bottom) {
    NSBitmapImageRep *r = it_grab(w);
    if (!r) { g_fail = 1; return -1; }
    CGFloat k = r.pixelsWide / NSWidth([[w contentView] bounds]);
    NSRect fr = [v convertRect:v.bounds toView:nil];
    CGFloat hi = 0;
    for (NSInteger y = (NSInteger)((NSMaxY(fr) - bottom) * k); y < (NSInteger)((NSMaxY(fr) - top) * k); y++)
        for (NSInteger x = (NSInteger)((NSMinX(fr) + 4) * k); x < (NSInteger)((NSMinX(fr) + 100) * k); x++) {
            NSColor *c = [[r colorAtX:x y:r.pixelsHigh - 1 - y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat l = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            if (l > hi) hi = l;
        }
    return hi;
}

/* Messages' SOStaticImageView: shows its _image as its layer's contents */
static BOOL so_wants(id s, SEL c) { (void)s; (void)c; return YES; }
static void so_update(id s, SEL c) {
    (void)c;
    NSImage *img = object_getIvar(s, class_getInstanceVariable(object_getClass(s), "_image"));
    [[s layer] setContents:img];
}

/* as on screen: the field's background (at its right, past the text), and
   the darkest and brightest grey over its text (its left) */
static void shot(NSWindow *w, NSTextField *f, CGFloat *bg, CGFloat *lo, CGFloat *hi) {
    NSBitmapImageRep *r = it_grab(w);
    if (!r) { g_fail = 1; *bg = -1; *lo = 1; *hi = 0; return; }
    CGFloat k = r.pixelsWide / NSWidth([[w contentView] bounds]);
    NSRect fr = NSInsetRect([f convertRect:f.bounds toView:nil], 2, 2);   /* window coordinates */
    { NSColor *c = [[r colorAtX:(NSInteger)((NSMaxX(fr) - 4) * k) y:r.pixelsHigh - 1 - (NSInteger)(NSMidY(fr) * k)]
                    colorUsingColorSpaceName:NSDeviceRGBColorSpace];
      *bg = (c.redComponent + c.greenComponent + c.blueComponent) / 3; }
    fr.size.width = 100;
    *lo = 1; *hi = 0;
    for (NSInteger y = (NSInteger)(NSMinY(fr) * k); y < (NSInteger)(NSMaxY(fr) * k); y++)
        for (NSInteger x = (NSInteger)(NSMinX(fr) * k); x < (NSInteger)(NSMaxX(fr) * k); x++) {
            NSColor *c = [[r colorAtX:x y:r.pixelsHigh - 1 - y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat l = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            if (l < *lo) *lo = l;
            if (l > *hi) *hi = l;
        }
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    /* Calendar's view class, present before the payload loads (ds_layerbg) */
    Class cal = objc_allocateClassPair([NSView class], "CalUILayerBackedView", 0);
    objc_registerClassPair(cal);
    Class smoothed = objc_allocateClassPair([NSTextField class], "CalUIITSmoothedField", 0);
    class_addMethod(smoothed, @selector(fontSmoothingBackgroundColor), (IMP)smooth_white, "@16@0:8");
    class_addMethod(smoothed, @selector(backgroundColorForFontSmoothing), (IMP)smooth_white, "@16@0:8");
    objc_registerClassPair(smoothed);
    Class so = objc_allocateClassPair([NSView class], "SOStaticImageView", 0);
    class_addIvar(so, "_image", sizeof(id), log2(sizeof(id)), "@\"NSImage\"");
    class_addMethod(so, @selector(wantsUpdateLayer), (IMP)so_wants, "c16@0:8");
    class_addMethod(so, @selector(updateLayer), (IMP)so_update, "v16@0:8");
    objc_registerClassPair(so);
    /* Calendar's record's rows; the smoothed field's stand-in is named only
       here, so only the records can hook it */
    it_fixes("it_textlayer", @{
        @"dm.layerbg.prefix.v2": @[ @{ @"prefix": @"CalUI", @"sentinel": @"CalUILayerBackedView", @"role": @"adaptive" } ],
        @"dm.appviews.smoothing.v1": @[ @{ @"class": @"NoSuchField", @"role": @"adaptive" },
                                        @{ @"class": @"CalUIITSmoothedField", @"role": @"adaptive" } ],
        /* and Messages' */
        @"dm.occurrence.static-image.v1": @[] });
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nTEXTLAYER FAIL\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    if (!act || !deact) { printf("missing payload symbols\nTEXTLAYER FAIL\n"); return 1; }
    deact();

    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 240, 200)
                                              styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [[w contentView] setWantsLayer:YES];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 20, 200, 40)];
    f.stringValue = @"MMM";
    f.font = [NSFont boldSystemFontOfSize:24];
    f.bezeled = NO; f.editable = NO; f.drawsBackground = YES;
    f.backgroundColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    f.textColor = [NSColor colorWithSRGBRed:0.15 green:0.15 blue:0.15 alpha:1];
    [[w contentView] addSubview:f];
    NSTextField *a = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 80, 200, 40)];
    a.bezeled = NO; a.editable = NO; a.drawsBackground = NO;
    a.attributedStringValue = [[NSAttributedString alloc] initWithString:@"MMM" attributes:@{
        NSFontAttributeName: [NSFont boldSystemFontOfSize:24],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.15 green:0.15 blue:0.15 alpha:1] }];
    NSView *calcell = [[cal alloc] initWithFrame:NSMakeRect(0, 70, 240, 60)];   /* a Calendar surface */
    a.frame = NSMakeRect(20, 10, 100, 40);
    [calcell addSubview:a];
    NSTextField *noon = [[smoothed alloc] initWithFrame:NSMakeRect(130, 10, 100, 40)];
    noon.bezeled = NO; noon.editable = NO; noon.drawsBackground = NO;
    noon.stringValue = @"Noon"; noon.font = [NSFont boldSystemFontOfSize:20];
    noon.textColor = [NSColor colorWithSRGBRed:0.2 green:0.2 blue:0.2 alpha:1];
    [calcell addSubview:noon];
    [[w contentView] addSubview:calcell];
    /* Calendar's weekday names: an opaque label on its own white, inside a
       header of another light colour */
    NSView *header = [[cal alloc] initWithFrame:NSMakeRect(0, 0, 240, 20)];
    [header setWantsLayer:YES];
    header.layer.backgroundColor = CGColorCreateGenericGray(0.92, 1);
    NSTextField *day = [[NSTextField alloc] initWithFrame:NSMakeRect(100, 2, 40, 16)];
    day.bezeled = NO; day.editable = NO; day.drawsBackground = YES;
    day.backgroundColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    day.stringValue = @"."; day.font = [NSFont systemFontOfSize:9];
    [header addSubview:day];
    [[w contentView] addSubview:header];
    /* like Messages' sign-in pane: the app's own white, under a layer-backed label */
    OwnWhite *pane = [[OwnWhite alloc] initWithFrame:NSMakeRect(0, 140, 240, 60)];
    NSTextField *ma = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 10, 200, 40)];
    ma.bezeled = NO; ma.editable = NO; ma.drawsBackground = NO;
    ma.attributedStringValue = a.attributedStringValue;
    [pane addSubview:ma];
    [[w contentView] addSubview:pane];
    [w orderFront:nil];
    /* Messages' sign-in: a light pane that is its static image view's own
       picture (darkened while dark), and on it a layer-backed label in a
       literal dark grey, engraved: a white shadow, here 16 points below so
       it can be told from the text */
    NSWindow *sw = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 460, 240, 80)
                                               styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [sw setReleasedWhenClosed:NO];
    [[sw contentView] setWantsLayer:YES];
    NSView *signin = [[so alloc] initWithFrame:NSMakeRect(0, 0, 240, 80)];
    [signin setWantsLayer:YES];
    [signin setLayerContentsRedrawPolicy:NSViewLayerContentsRedrawNever];
    NSImage *paneimg = [[NSImage alloc] initWithSize:NSMakeSize(240, 80)];
    [paneimg lockFocus]; [[NSColor colorWithSRGBRed:0.93 green:0.93 blue:0.93 alpha:1] set]; NSRectFill(NSMakeRect(0, 0, 240, 80)); [paneimg unlockFocus];
    object_setIvar(signin, class_getInstanceVariable(so, "_image"), paneimg);
    NSShadow *engrave = [[NSShadow alloc] init];
    engrave.shadowColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    engrave.shadowOffset = NSMakeSize(0, -16); engrave.shadowBlurRadius = 0;
    NSTextField *sl = [[NSTextField alloc] initWithFrame:NSMakeRect(4, 10, 110, 60)];
    sl.bezeled = NO; sl.editable = NO; sl.drawsBackground = NO;
    sl.attributedStringValue = [[NSAttributedString alloc] initWithString:@"MMM" attributes:@{
        NSFontAttributeName: [NSFont boldSystemFontOfSize:24],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.42 green:0.42 blue:0.42 alpha:1],
        NSShadowAttributeName: engrave }];
    [signin addSubview:sl];
    /* and Messages' "Not Now": a borderless button's own title, the same
       engraved blue-grey, drawn by its cell on the pane */
    NSButton *nn = [[NSButton alloc] initWithFrame:NSMakeRect(120, 10, 110, 40)];
    nn.bordered = NO;
    nn.attributedTitle = [[NSAttributedString alloc] initWithString:@"MMM" attributes:@{
        NSFontAttributeName: [NSFont boldSystemFontOfSize:20],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.36 green:0.40 blue:0.51 alpha:1],
        NSShadowAttributeName: engrave }];
    [signin addSubview:nn];
    [[sw contentView] addSubview:signin];
    [sw orderFront:nil];
    /* not layer-backed: a label over the app's own white */
    NSWindow *pw = [[NSWindow alloc] initWithContentRect:NSMakeRect(460, 200, 240, 80)
                                               styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [pw setReleasedWhenClosed:NO];
    OwnWhite *paper = [[OwnWhite alloc] initWithFrame:NSMakeRect(0, 0, 240, 80)];
    [pw setContentView:paper];
    NSTextField *pa = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 20, 200, 40)];
    pa.bezeled = NO; pa.editable = NO; pa.drawsBackground = NO;
    pa.attributedStringValue = a.attributedStringValue;
    [paper addSubview:pa];
    [pw orderFront:nil];
    settle();
    int textlayer = 0;
    for (CALayer *l in f.layer.sublayers) if ([NSStringFromClass([l class]) isEqual:@"NSTextLayer"]) textlayer = 1;
    printf("  the field renders through an NSTextLayer: %s\n", textlayer ? "yes" : "no");
    CGFloat bg, lo, hi;
    shot(w, f, &bg, &lo, &hi);
    printf("  light: background %.2f, text darkest %.2f\n", bg, lo);
    expect("light: the field is white with dark text", bg > 0.95 && lo < 0.3);
    {   CGFloat engraving = band_max(sw, sl, 30, 40);
        printf("  light: under Messages' engraved label %.2f\n", engraving);
        expect("light: Messages' label is engraved (white below it, on its 0.93 pane)", engraving > 0.98); }
    act(); settle();
    shot(w, f, &bg, &lo, &hi);
    printf("  dark:  background %.2f, text brightest %.2f\n", bg, hi);
    expect("dark: the field's white is dark", bg < 0.25);
    expect("dark: its text is light", hi > 0.7);
    shot(w, a, &bg, &lo, &hi);
    printf("  dark:  attributed label on %.2f, text brightest %.2f\n", bg, hi);
    expect("dark: a label's literal dark attributed text is light", bg < 0.3 && hi > 0.7);
    /* redrawn by the app (not the switch): the text layer draws it again */
    for (CALayer *l in noon.layer.sublayers) [l setNeedsDisplay];
    [noon setNeedsDisplay:YES];
    settle();
    shot(w, noon, &bg, &lo, &hi);
    int body = light_neutral(w, noon);
    printf("  dark:  smoothed label on %.2f, text brightest %.2f, light grey pixels %d\n", bg, hi, body);
    expect("dark: Calendar's smoothed label is light after the app redraws it", bg < 0.3 && hi > 0.7);
    expect("dark: ... smoothed for its dark background (grey, not fringed)", body >= 20);
    {   /* the colour it smooths against, asked directly: the layer's dark, not white */
        NSColor *c = [[noon performSelector:@selector(fontSmoothingBackgroundColor)] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
        NSColor *d = [[noon performSelector:@selector(backgroundColorForFontSmoothing)] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
        expect("dark: the colour it names for smoothing is dark (both getters)",
               c && d && c.redComponent < 0.3 && d.redComponent < 0.3); }
    {   CGFloat dbg, dlo, dhi, hbg;
        shot(w, day, &dbg, &dlo, &dhi);
        NSBitmapImageRep *r = it_grab(w);
        hbg = -1;
        if (r) {
            CGFloat k = r.pixelsWide / NSWidth([[w contentView] bounds]);
            NSRect hr = [header convertRect:NSMakeRect(200, 10, 1, 1) toView:nil];
            NSColor *c = [[r colorAtX:(NSInteger)(NSMinX(hr) * k) y:r.pixelsHigh - 1 - (NSInteger)(NSMinY(hr) * k)] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            hbg = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
        }
        printf("  dark:  weekday label's background %.3f, its header %.3f\n", dbg, hbg);
        expect("dark: a label in Calendar's view shows its container, no box", hbg >= 0 && hbg < 0.3 && fabs(dbg - hbg) < 0.02);
    }
    {   [signin setNeedsDisplay:YES]; [signin updateLayer]; settle();   /* as ds_occurrence_apply asks, after a switch */
        CGFloat pane = band_max(sw, signin, 2, 6), text = band_max(sw, sl, 6, 18), engraving = band_max(sw, sl, 30, 40);
        printf("  dark:  Messages' pane %.2f, its label's text brightest %.2f, below it %.2f\n", pane, text, engraving);
        expect("dark: Messages' pane is dark", pane < 0.3);
        expect("dark: ... its engraved label's text is light", text > 0.7);
        expect("dark: ... with no light engraving under it", engraving < 0.4);
        CGFloat title = band_max(sw, nn, 4, 26);
        printf("  dark:  its button's own title brightest %.2f\n", title);
        expect("dark: ... a button's own title on it is light", title > 0.7);
    }
    shot(w, ma, &bg, &lo, &hi);
    printf("  dark:  layer-backed label on the app's own %.2f, text darkest %.2f\n", bg, lo);
    expect("dark: a text layer over the app's own white: text stays dark", bg > 0.95 && lo < 0.3);
    shot(pw, pa, &bg, &lo, &hi);
    printf("  dark:  plain label on the app's own %.2f, text darkest %.2f\n", bg, lo);
    expect("dark: over the app's own white, not a text layer: text stays dark", bg > 0.95 && lo < 0.3);
    deact(); settle();
    shot(w, f, &bg, &lo, &hi);
    printf("  light again: background %.2f, text darkest %.2f\n", bg, lo);
    expect("light again: white with dark text", bg > 0.95 && lo < 0.3);
    shot(w, a, &bg, &lo, &hi);
    expect("light again: the label's text is dark", lo < 0.3);
    shot(w, noon, &bg, &lo, &hi);
    expect("light again: the smoothed label's text is dark", lo < 0.3);
    shot(w, day, &bg, &lo, &hi);
    expect("light again: the weekday label draws its own white", bg > 0.97);
} printf("%s\n", g_fail ? "TEXTLAYER FAIL" : "TEXTLAYER OK"); return g_fail; }
