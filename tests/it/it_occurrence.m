#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <stdlib.h>
#include "ds_occurrence.h"
#include "ds_paint.h"
#include "ds_params.h"
#include "it_fixes.h"
#include "it_grab.h"

/* Integration test for ds_occurrence. Stands in for CalendarDraw's
   +[CalDrawImageRendering cachedImageForOccurrenceColor:options:], which
   renders an event's box as a pale tile of its calendar colour with a
   darker border (Calendar's week view sets it as the box's layer contents).
   Last line: OCCURRENCE OK / OCCURRENCE FAIL. */

static int g_fail = 0;
@interface NSObject (ITTwinScroller)
- (id)initIsDark:(BOOL)dark;
@end
/* a scroller with a dark style of its own, chosen at init (Reminders'):
   seven image properties kept in a dictionary */
static NSImage *g_light_art, *g_dark_art;
static char k_twprops;
static NSMutableDictionary *twprops(id self) {
    NSMutableDictionary *d = objc_getAssociatedObject(self, &k_twprops);
    if (!d) { d = [NSMutableDictionary dictionary]; objc_setAssociatedObject(self, &k_twprops, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return d;
}
static const char *g_twp[] = { "trackImage", "knobTop", "knobMid", "knobBot", "knobTopRollover", "knobMidRollover", "knobBotRollover" };
static id tw_get(id self, SEL _cmd) { return twprops(self)[NSStringFromSelector(_cmd)]; }
static void tw_set(id self, SEL _cmd, id v) {
    NSString *n = NSStringFromSelector(_cmd);
    n = [[[n substringWithRange:NSMakeRange(3, 1)] lowercaseString] stringByAppendingString:[n substringWithRange:NSMakeRange(4, n.length - 5)]];
    if (v) twprops(self)[n] = v; else [twprops(self) removeObjectForKey:n];
}
static signed char tw_isdark(id self, SEL _cmd) { (void)_cmd; return [twprops(self)[@"_dark"] boolValue]; }
static id tw_init(id self, SEL _cmd, signed char dark) {
    (void)_cmd;
    struct objc_super sup = { self, [NSView class] };
    self = ((id (*)(struct objc_super *, SEL, NSRect))objc_msgSendSuper)(&sup, @selector(initWithFrame:), NSMakeRect(0, 0, 15, 60));
    twprops(self)[@"_dark"] = @(dark != 0);
    for (unsigned i = 0; i < 7; i++) twprops(self)[[NSString stringWithUTF8String:g_twp[i]]] = dark ? g_dark_art : g_light_art;
    return self;
}
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

static NSImage *g_tile;
static id tile(id s, SEL c, id color, id options) { (void)s; (void)c; (void)color; (void)options; return g_tile; }

/* CalendarDraw's tiles are an NSImage subclass that also answers the colour
   to smooth text over it with (refreshAppearance asks a month bar's) */
static NSColor *g_tile_smoothing;
static id tile_smoothing(id s, SEL c) { (void)s; (void)c; return g_tile_smoothing; }

/* a 2x tile, 8x8 points: pale lilac inside a dark purple border */
static NSImage *make_tile(void) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:16 pixelsHigh:16
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    for (int y = 0; y < 16; y++) for (int x = 0; x < 16; x++) {
        int edge = x < 2 || y < 2 || x > 13 || y > 13;
        [rep setColor:edge ? [NSColor colorWithDeviceRed:0.45 green:0.20 blue:0.55 alpha:1]
                           : [NSColor colorWithDeviceRed:0.85 green:0.78 blue:0.92 alpha:1] atX:x y:y];
    }
    [rep setSize:NSMakeSize(8, 8)];
    Class sub = objc_allocateClassPair([NSImage class], "CalDrawTileImage", 0);
    class_addMethod(sub, @selector(fontSmoothingColor), (IMP)tile_smoothing, "@16@0:8");
    objc_registerClassPair(sub);
    g_tile_smoothing = [NSColor colorWithDeviceRed:0.85 green:0.78 blue:0.92 alpha:1];
    NSImage *img = [[sub alloc] initWithSize:NSMakeSize(8, 8)];
    [img addRepresentation:rep];
    return img;
}
static NSColor *px(NSImage *img, int x, int y) {
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return nil;
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithCGImage:cg];
    return [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
}
static CGFloat lum(NSColor *c) { return c ? (c.redComponent + c.greenComponent + c.blueComponent) / 3 : -1; }

/* Calendar's week-view hour lines: CalUIDayLayerGridlineView's layer is
   filled with -_backgroundColor, a pattern colour (a CGColor) of light grey
   lines on clear, one tile the height of the view */
static CGColorRef g_grid;
static CGColorRef grid_bg(id s, SEL c) { (void)s; (void)c; return g_grid; }
static int g_grid_marked;
static void grid_mark(id s, SEL c, BOOL f) {
    if (f) g_grid_marked++;
    struct objc_super sup = { s, [NSView class] };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, c, f);
}
/* the pattern as the layer would show it, w x h points at 1x: its grey and alpha at (x, y from the top) */
static void pattern_px(CGColorRef c, int w, int h, int x, int y, CGFloat *grey, CGFloat *alpha) {
    unsigned char *px = calloc((size_t)w * h, 4);
    CGColorSpaceRef sp = CGColorSpaceCreateDeviceRGB();
    CGContextRef bc = CGBitmapContextCreate(px, w, h, 8, w * 4, sp, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(sp);
    CGContextSetFillColorWithColor(bc, c);
    CGContextFillRect(bc, CGRectMake(0, 0, w, h));
    unsigned char *p = px + ((size_t)y * w + x) * 4;   /* bitmap rows run top down */
    *alpha = p[3] / 255.0;
    *grey = p[3] ? (p[0] + p[1] + p[2]) / 3.0 / p[3] : 0;
    CGContextRelease(bc); free(px);
}

/* Calendar's faders: a CalUILayerBackedView whose updateLayer shows its
   _image ivar, a named white-to-clear image (timeLineFaderWhiteTop, ...) */
static NSImage *g_shown;
static int g_fader_updates;
static void fader_update(id s, SEL c) {
    (void)c; g_fader_updates++;
    g_shown = object_getIvar(s, class_getInstanceVariable(object_getClass(s), "_image"));
}
static NSImage *white_fade(NSString *name) {
    NSImage *i = [NSImage imageWithSize:NSMakeSize(4, 20) flipped:NO drawingHandler:^BOOL(NSRect rr) {
        [[[NSGradient alloc] initWithStartingColor:[NSColor whiteColor] endingColor:[NSColor clearColor]] drawInRect:rr angle:-90];
        return YES; }];
    [i setName:name];
    return i;
}

/* Calendar's month view: an all-day event's bar, a CalUIDotOccurrence (a
   CalUILayerBackedView), whose refreshAppearance stores CalendarDraw's
   +[CalDrawMonthOccurrence backgroundImageForColor:...] as its image; only
   its updateLayer puts that on the layer, and its redraw policy is Never */
static id bar(id s, SEL c, id color, char sel, char reply, char maybe, char allday, char fl, char fr) {
    (void)s; (void)c; (void)color; (void)sel; (void)reply; (void)maybe; (void)allday; (void)fl; (void)fr; return g_tile; }
static NSImage *g_bar_stored, *g_bar_shown;
static int g_bar_steps;   /* 1 = refreshed, 2 = then updated */
static id g_bar_smoothing;
static void dot_refresh(id s, SEL c) {
    (void)s; (void)c;
    g_bar_stored = ((id (*)(id, SEL, id, char, char, char, char, char, char))objc_msgSend)(objc_getClass("CalDrawMonthOccurrence"),
        @selector(backgroundImageForColor:selected:needsReply:isStatusMaybe:isAllDay:flatLeft:flatRight:), nil, 0, 0, 0, 1, 0, 0);
    g_bar_smoothing = [g_bar_stored performSelector:@selector(fontSmoothingColor)];   /* as Calendar does: throws if it cannot */
    g_bar_steps = 1;
}
static void dot_update(id s, SEL c) { (void)s; (void)c; g_bar_shown = g_bar_stored; if (g_bar_steps == 1) g_bar_steps = 2; }

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        g_tile = make_tile();
        Class r = objc_allocateClassPair([NSObject class], "CalDrawImageRendering", 0);
        objc_registerClassPair(r);
        class_addMethod(object_getClass(r), @selector(cachedImageForOccurrenceColor:options:), (IMP)tile, "@32@0:8@16@24"   /* as on 10.9: options is an object */);
        id (*get)(id, SEL, id, id) = (id (*)(id, SEL, id, id))objc_msgSend;
        SEL s = @selector(cachedImageForOccurrenceColor:options:);
        /* Calendar's fixes, only for an app whose record lists them */
        it_fixes("it_occurrence", @{});
        ds_params_load();
        ds_occurrence_install();
        ds_set_active(1);
        expect("not listed: the app's own tile, active", get(r, s, nil, 0) == g_tile);
        ds_set_active(0);
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.calendar.v1": @[] });
        ds_params_load();
        ds_occurrence_install();
        ds_occurrence_install();   /* idempotent */

        expect("inactive: the app's own tile", get(r, s, nil, 0) == g_tile);
        ds_set_active(1);
        NSImage *d = get(r, s, nil, 0);
        expect("active: another tile", d && d != g_tile);
        expect("active: same size in points", d && NSEqualSizes([d size], [g_tile size]));
        NSColor *fill = px(d, 8, 8), *edge = px(d, 0, 8);
        printf("  dark tile: fill %.2f, border %.2f\n", lum(fill), lum(edge));
        expect("active: the pale fill is dark", lum(fill) >= 0 && lum(fill) < 0.3);
        expect("active: ... and keeps its hue (blue over green)", fill && fill.blueComponent > fill.greenComponent);
        expect("active: the dark border is light", lum(edge) > 0.5);
        expect("active: asked again, the same dark tile", get(r, s, nil, 0) == d);
        ds_set_active(0);
        expect("inactive again: the app's own tile", get(r, s, nil, 0) == g_tile);

        Class mo = objc_allocateClassPair([NSObject class], "CalDrawMonthOccurrence", 0);
        objc_registerClassPair(mo);
        class_addMethod(object_getClass(mo), @selector(backgroundImageForColor:selected:needsReply:isStatusMaybe:isAllDay:flatLeft:flatRight:),
                        (IMP)bar, "@48@0:8@16c24c28c32c36c40c44");
        ds_occurrence_install();
        id (*getbar)(id, SEL, id, char, char, char, char, char, char) = (id (*)(id, SEL, id, char, char, char, char, char, char))objc_msgSend;
        SEL bs = @selector(backgroundImageForColor:selected:needsReply:isStatusMaybe:isAllDay:flatLeft:flatRight:);
        expect("inactive: the app's own month bar", getbar(mo, bs, nil, 0, 0, 0, 1, 0, 0) == g_tile);
        ds_set_active(1);
        NSImage *db = getbar(mo, bs, nil, 0, 0, 0, 1, 0, 0);
        expect("active: the month bar is the dark tile", db && db != g_tile && db == d);
        expect("active: ... and answers what the app's tile answers",
               [db respondsToSelector:@selector(fontSmoothingColor)] && [db performSelector:@selector(fontSmoothingColor)] == g_tile_smoothing);
        ds_set_active(0);

        /* a 10x40 tile: clear, a light grey line at rows 19-20 */
        NSImage *grid = [NSImage imageWithSize:NSMakeSize(10, 40) flipped:NO drawingHandler:^BOOL(NSRect rr) {
            (void)rr; [[NSColor colorWithCalibratedWhite:0.88 alpha:1] set]; NSRectFill(NSMakeRect(0, 19, 10, 2)); return YES; }];
        g_grid = CGColorRetain([[NSColor colorWithPatternImage:grid] CGColor]);
        Class gv = objc_allocateClassPair([NSView class], "CalUIDayLayerGridlineView", 0);
        class_addMethod(gv, @selector(_backgroundColor), (IMP)grid_bg, "^{CGColor=}16@0:8");
        class_addMethod(gv, @selector(setNeedsDisplay:), (IMP)grid_mark, "v20@0:8c16");
        objc_registerClassPair(gv);
        NSWindow *gw = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 40)
                                                   styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:YES];
        [gw setReleasedWhenClosed:NO];
        NSView *gridv = [[gv alloc] initWithFrame:NSMakeRect(0, 0, 10, 40)];
        [[gw contentView] addSubview:gridv];
        ds_occurrence_install();
        CGColorRef (*bgget)(id, SEL) = (CGColorRef (*)(id, SEL))objc_msgSend;
        CGFloat gy, ga;
        pattern_px(g_grid, 10, 40, 5, 20, &gy, &ga);
        expect("inactive: the app's own lines", bgget(gridv, @selector(_backgroundColor)) == g_grid && gy > 0.8);
        ds_set_active(1);
        CGColorRef dg = bgget(gridv, @selector(_backgroundColor));
        expect("active: another pattern", dg && dg != g_grid && CGColorGetPattern(dg));
        if (dg && CGColorGetPattern(dg)) {
            pattern_px(dg, 10, 40, 5, 20, &gy, &ga);
            printf("  dark line: grey %.2f alpha %.2f\n", gy, ga);
            expect("active: the light line is dark", ga > 0.9 && gy < 0.35);
            pattern_px(dg, 10, 40, 5, 5, &gy, &ga);
            expect("active: ... and clear stays clear", ga < 0.05);
        }
        expect("active: asked again, the same dark pattern", bgget(gridv, @selector(_backgroundColor)) == dg);
        g_grid_marked = 0;
        ds_set_active(0);
        ds_occurrence_apply();
        expect("a switch redisplays the gridlines", g_grid_marked > 0);
        /* the view's updateLayer asks again only when its height or colour key
           changes: a switch swaps the pattern on its layer itself */
        [gridv setWantsLayer:YES];
        [[gridv layer] setBackgroundColor:g_grid];
        ds_set_active(1);
        ds_occurrence_apply();
        CGColorRef lb = [[gridv layer] backgroundColor];
        expect("switched dark: the layer shows the dark lines", lb && lb != g_grid && CGColorGetPattern(lb)
               && lb == bgget(gridv, @selector(_backgroundColor)));
        ds_set_active(0);
        ds_occurrence_apply();
        expect("switched light: the layer shows the app's own again", [[gridv layer] backgroundColor] == g_grid);

        Class lb2 = objc_allocateClassPair([NSView class], "CalUILayerBackedView", 0);
        class_addIvar(lb2, "_image", sizeof(id), 3, "@\"NSImage\"");
        class_addMethod(lb2, @selector(updateLayer), (IMP)fader_update, "v16@0:8");
        objc_registerClassPair(lb2);
        Class dot = objc_allocateClassPair(lb2, "CalUIDotOccurrence", 0);
        class_addMethod(dot, @selector(refreshAppearance), (IMP)dot_refresh, "v16@0:8");
        class_addMethod(dot, @selector(updateLayer), (IMP)dot_update, "v16@0:8");
        objc_registerClassPair(dot);
        /* Messages' SOStaticImageView: the same shape (an _image its updateLayer
           shows), any light image: the sign-in backdrop, scroll-edge fades */
        Class so = objc_allocateClassPair([NSView class], "SOStaticImageView", 0);
        class_addIvar(so, "_image", sizeof(id), 3, "@\"NSImage\"");
        class_addMethod(so, @selector(updateLayer), (IMP)fader_update, "v16@0:8");
        objc_registerClassPair(so);
        Ivar iv_so = class_getInstanceVariable(so, "_image");
        NSImage *backdrop = white_fade(nil);
        NSImage *ink = [NSImage imageWithSize:NSMakeSize(4, 4) flipped:NO drawingHandler:^BOOL(NSRect rr) {
            [[NSColor colorWithCalibratedWhite:0.1 alpha:1] set]; NSRectFill(rr); return YES; }];
        NSView *sov = [[so alloc] initWithFrame:NSMakeRect(0, 0, 4, 20)], *sdark = [[so alloc] initWithFrame:NSMakeRect(0, 0, 4, 4)];
        /* object_setIvar does not retain: the views outlive this pool (their
           window stays in the app's list, and a later case's switch walks it) */
        [backdrop retain]; [ink retain];
        object_setIvar(sov, iv_so, backdrop); object_setIvar(sdark, iv_so, ink);
        [[gw contentView] addSubview:sov];
        Ivar imv = class_getInstanceVariable(lb2, "_image");
        NSImage *fade = white_fade(@"timeLineFaderWhiteTop"), *other = white_fade(@"SomethingElse");
        NSView *fv = [[lb2 alloc] initWithFrame:NSMakeRect(0, 0, 4, 20)], *ov = [[lb2 alloc] initWithFrame:NSMakeRect(0, 0, 4, 20)];
        [fade retain]; [other retain];
        object_setIvar(fv, imv, fade); object_setIvar(ov, imv, other);
        [[gw contentView] addSubview:fv]; [[gw contentView] addSubview:ov];
        /* Messages' fader is its own fix: Calendar's listing doesn't bring it */
        ds_occurrence_install();
        ds_set_active(1);
        [sov updateLayer];
        expect("Calendar's fix only: Messages' image is its own", g_shown == backdrop);
        ds_set_active(0);
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.calendar.v1": @[], @"dm.occurrence.static-image.v1": @[] });
        ds_params_load();
        ds_occurrence_install();
        [fv updateLayer];
        expect("inactive: the fader shows the app's white", g_shown == fade);
        ds_set_active(1);
        [fv updateLayer];
        NSColor *top = px(g_shown, 2, 1);   /* rows from the top: the opaque end */
        expect("active: the fader shows a dark copy", g_shown && g_shown != fade && lum(top) >= 0 && lum(top) < 0.25);
        expect("active: ... its ivar is the app's own again after", object_getIvar(fv, imv) == fade);
        [ov updateLayer];
        expect("active: an image of another name is left alone", g_shown == other);
        [sov updateLayer];
        expect("active: Messages' light image shows a dark copy",
               g_shown && g_shown != backdrop && lum(px(g_shown, 2, 1)) >= 0 && lum(px(g_shown, 2, 1)) < 0.25);
        expect("active: ... its ivar is the app's own again after", object_getIvar(sov, iv_so) == backdrop);
        [sdark updateLayer];
        expect("active: a dark image of Messages' is left alone", g_shown == ink);
        /* its redraw policy is Never: setNeedsDisplay: does not re-run updateLayer */
        g_fader_updates = 0;
        ds_set_active(0);
        ds_occurrence_apply();
        expect("a switch re-runs the faders' updateLayer (only)", g_fader_updates == 2);
        expect("switched light: the app's white", g_shown == fade);
        ds_set_active(1);
        ds_occurrence_apply();
        expect("switched dark: the dark copy", g_shown && g_shown != fade && g_shown != other);
        ds_set_active(0);
        /* the switch re-runs a bar's refreshAppearance, then puts it on its layer */
        NSView *dv = [[dot alloc] initWithFrame:NSMakeRect(0, 0, 4, 20)];
        [[gw contentView] addSubview:dv];
        g_bar_steps = 0;
        ds_set_active(1);
        ds_occurrence_apply();
        expect("switched dark: the bar is refreshed, then shown", g_bar_steps == 2 && g_bar_shown == d);
        g_bar_steps = 0;
        ds_set_active(0);
        ds_occurrence_apply();
        expect("switched light: the bar shows the app's own", g_bar_steps == 2 && g_bar_shown == g_tile);
        expect("inactive again: the app's own lines", bgget(gridv, @selector(_backgroundColor)) == g_grid);
    }
    @autoreleasepool {
        /* System Preferences' speakers: an image view of its own class showing
           a dark grey glyph on the dark window */
        NSImage *glyph = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
        [glyph lockFocus];
        [[NSColor colorWithCalibratedWhite:0.3 alpha:1] set];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(2, 2, 12, 12)] fill];
        [glyph unlockFocus];
        Class gv = objc_allocateClassPair([NSImageView class], "ITGlyphImageView", 0);
        objc_registerClassPair(gv);
        NSImageView *(^make)(Class) = ^NSImageView *(Class k) {
            NSImageView *v = [[k alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
            [v setImage:glyph]; [v setImageScaling:NSImageScaleNone];
            NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
            [w setContentView:v];
            return v; };
        NSImageView *listed = make(gv), *plainv = make([NSImageView class]);
        CGFloat (^centre)(NSView *) = ^CGFloat(NSView *v) {
            NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
            [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
            return lum([rep colorAtX:rep.pixelsWide / 2 y:rep.pixelsHigh / 2]); };
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.image-view.v1": @[ @{ @"class": @"NoSuchImageView" }, @{ @"class": @"ITGlyphImageView" } ] });
        ds_params_load();
        ds_occurrence_install();
        ds_occurrence_install();   /* idempotent */
        expect("image view, inactive: its own dark glyph", centre(listed) >= 0 && centre(listed) < 0.4);
        ds_set_active(1);
        expect("image view, active: a listed view's dark glyph draws light", centre(listed) > 0.5);
        expect("image view, active: ... its image unchanged", [listed image] == glyph);
        expect("image view, active: an unlisted view's stays dark", centre(plainv) >= 0 && centre(plainv) < 0.4);
        ds_set_active(0);
        expect("image view, inactive again: its own dark glyph", centre(listed) >= 0 && centre(listed) < 0.4);
    }
    @autoreleasepool {
        /* Safari's address field: a view that paints its background with
           NSDrawThreePartImage from light images of its own */
        NSImage *(^white)(void) = ^NSImage *{ NSImage *i = [[NSImage alloc] initWithSize:NSMakeSize(8, 20)];
            [i lockFocus]; [[NSColor whiteColor] set]; NSRectFill(NSMakeRect(0, 0, 8, 20)); [i unlockFocus]; return i; };
        static NSImage *cap, *fill; cap = white(); fill = white();
        IMP drawit = imp_implementationWithBlock(^(id v, NSRect r) { (void)r;
            NSDrawThreePartImage([v bounds], cap, fill, cap, NO, NSCompositeSourceOver, 1, NO); });
        Class tp = objc_allocateClassPair([NSView class], "ITThreePartView", 0);
        class_addMethod(tp, @selector(drawRect:), drawit, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(tp);
        Class tq = objc_allocateClassPair([NSView class], "ITThreePartOther", 0);
        class_addMethod(tq, @selector(drawRect:), drawit, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(tq);
        /* Calculator's display: the same, with NSDrawNinePartImage */
        IMP drawnine = imp_implementationWithBlock(^(id v, NSRect r) { (void)r;
            NSDrawNinePartImage([v bounds], cap, fill, cap, fill, fill, fill, cap, fill, cap, NSCompositeSourceOver, 1, NO); });
        Class np = objc_allocateClassPair([NSView class], "ITNinePartView", 0);
        class_addMethod(np, @selector(drawRect:), drawnine, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(np);
        NSView *(^inwin)(Class) = ^NSView *(Class k) {
            NSView *v = [[k alloc] initWithFrame:NSMakeRect(0, 0, 60, 20)];
            NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
            [w setContentView:v]; return v; };
        NSView *tpv = inwin(tp), *tqv = inwin(tq), *npv = inwin(np);
        CGFloat (^mid)(NSView *) = ^CGFloat(NSView *v) {
            NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
            [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
            return lum([rep colorAtX:rep.pixelsWide / 2 y:rep.pixelsHigh / 2]); };
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.drawn-images.v2": @[ @{ @"class": @"NoSuchView" }, @{ @"class": @"ITThreePartView" }, @{ @"class": @"ITNinePartView" } ] });
        ds_params_load();
        ds_occurrence_install();
        ds_occurrence_install();   /* idempotent */
        expect("drawn images, inactive: its own white", mid(tpv) > 0.9);
        ds_set_active(1);
        expect("drawn images, active: a listed view's light images draw dark", mid(tpv) >= 0 && mid(tpv) < 0.3);
        expect("drawn images, active: an unlisted view's stay light", mid(tqv) > 0.9);
        expect("drawn images, active: a listed view's nine-part images draw dark", mid(npv) >= 0 && mid(npv) < 0.3);
        ds_set_active(0);
        expect("drawn images, inactive again: its own white", mid(tpv) > 0.9);
        expect("drawn images, inactive again: nine-part, its own white", mid(npv) > 0.9);
    }
    @autoreleasepool {
        /* Automator's bottom bars: views that draw light images of their own
           with NSImage's own methods (dm.occurrence.image-draw.v1) */
#define RECT_ENC "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"
        NSImage *gloss = [[NSImage alloc] initWithSize:NSMakeSize(60, 20)];
        [gloss lockFocus]; [[NSColor whiteColor] set]; NSRectFill(NSMakeRect(0, 0, 60, 20)); [gloss unlockFocus];
        Class (^cls)(const char *, id) = ^Class(const char *name, id draw) {
            Class k = objc_allocateClassPair([NSView class], name, 0);
            if (draw) class_addMethod(k, @selector(drawRect:), imp_implementationWithBlock(draw), RECT_ENC);
            objc_registerClassPair(k); return k; };
        id drawgloss = ^(id v, NSRect r) { (void)r;
            [gloss drawInRect:[v bounds] fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1]; };
        /* a splitter: another method of drawRect:'s type, -compositeToPoint:operation: */
        Class dv = cls("ITGlossyDivider", ^(id v, NSRect r) { [(NSSplitView *)v drawDividerInRect:r]; });
        class_addMethod(dv, @selector(drawDividerInRect:), imp_implementationWithBlock(^(id v, NSRect r) { (void)v; (void)r;
            [gloss compositeToPoint:NSZeroPoint operation:NSCompositeSourceOver]; }), RECT_ENC);
        /* a button on the bar: composes its image off screen, then draws that */
        Class bt = cls("ITGlossyButton", ^(id v, NSRect r) { (void)r;
            NSImage *made = [[NSImage alloc] initWithSize:NSMakeSize(60, 20)];
            [made lockFocus];
            [gloss drawInRect:NSMakeRect(0, 0, 60, 20) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
            [made unlockFocus];
            [made drawInRect:[v bounds] fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil]; });
        Class hd = cls("ITGlossyHolder", nil);
        NSView *(^put)(Class, Class) = ^NSView *(Class k, Class in) {
            NSView *v = [[k alloc] initWithFrame:NSMakeRect(0, 0, 60, 20)], *h = [[in alloc] initWithFrame:v.frame];
            NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
            [h addSubview:v]; [w setContentView:h]; return v; };
        NSView *bar = put(cls("ITGlossyBar", drawgloss), [NSView class]), *other = put(cls("ITGlossyOther", drawgloss), [NSView class]);
        NSView *divider = put(dv, [NSView class]), *held = put(bt, hd), *loose = put(bt, [NSView class]);
        CGFloat (^mid)(NSView *) = ^CGFloat(NSView *v) {
            NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
            [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
            return lum([rep colorAtX:rep.pixelsWide / 2 y:rep.pixelsHigh / 2]); };
        BOOL (^dark)(NSView *) = ^BOOL(NSView *v) { CGFloat l = mid(v); return l >= 0 && l < 0.3; };
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.image-draw.v1": @[ @{ @"class": @"NoSuchView" }, @{ @"class": @"ITGlossyBar" },
            @{ @"class": @"ITGlossyDivider", @"selector": @"drawDividerInRect:" },
            @{ @"class": @"ITGlossyButton", @"within": @"ITGlossyHolder" } ] });
        ds_params_load();
        ds_occurrence_install();
        ds_occurrence_install();   /* idempotent */
        expect("image draw, inactive: their own white", mid(bar) > 0.9 && mid(divider) > 0.9 && mid(held) > 0.9);
        ds_set_active(1);
        expect("image draw, active: a listed view's light image draws dark", dark(bar));
        expect("image draw, active: and again (the copy is not inverted back)", dark(bar));
        expect("image draw, active: an unlisted view's stays light", mid(other) > 0.9);
        expect("image draw, active: a listed method other than drawRect:", dark(divider));
        expect("image draw, active: one composed off screen is inverted once", dark(held));
        expect("image draw, active: one not within the listed class stays light", mid(loose) > 0.9);
        ds_set_active(0);
        expect("image draw, inactive again: their own white", mid(bar) > 0.9 && mid(divider) > 0.9 && mid(held) > 0.9);
    }
    @autoreleasepool {
        /* Reminders' paper card: a view whose layer shows a light image of
           its own as its contents (AppKit's _NSImageLayerContents) */
        NSImage *paper = [[NSImage alloc] initWithSize:NSMakeSize(40, 40)];
        [paper lockFocus]; [[NSColor colorWithCalibratedRed:0.96 green:0.95 blue:0.90 alpha:1] set];
        NSRectFill(NSMakeRect(0, 0, 40, 40)); [paper unlockFocus];
        Class lv = objc_allocateClassPair([NSView class], "ITLayerImageView", 0);
        objc_registerClassPair(lv);
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.layer-image.v1": @[ @{ @"class": @"NoSuchView" }, @{ @"class": @"ITLayerImageView" } ] });
        ds_params_load();
        ds_occurrence_install();
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 300, 180, 60) styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        [w setReleasedWhenClosed:NO];
        [[w contentView] setWantsLayer:YES];
        NSView *listed = [[lv alloc] initWithFrame:NSMakeRect(0, 0, 60, 60)], *other = [[NSView alloc] initWithFrame:NSMakeRect(60, 0, 60, 60)];
        for (NSView *v in @[ listed, other ]) { [v setWantsLayer:YES]; [[w contentView] addSubview:v]; [[v layer] setContents:[paper layerContentsForContentsScale:[[v layer] contentsScale]]]; }   /* as AppKit wraps it */
        [w orderFront:nil];
        CGFloat (^at)(CGFloat) = ^CGFloat(CGFloat x) {
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
            NSBitmapImageRep *r = it_grab(w);
            if (!r) return -1;
            return lum([r colorAtX:(NSInteger)(x / 180 * r.pixelsWide) y:r.pixelsHigh / 2]); };
        expect("layer image, inactive: its own light paper", at(30) > 0.85);
        ds_set_active(1); ds_occurrence_apply();
        expect("layer image, active: a listed view's paper is dark", at(30) >= 0 && at(30) < 0.3);
        expect("layer image, active: an unlisted view's stays light", at(90) > 0.85);
        expect("layer image, active: ... the layer keeps the app's image", [[listed layer] contents] != nil);
        /* launched dark: the app gives its view the image while active */
        NSView *late = [[lv alloc] initWithFrame:NSMakeRect(120, 0, 60, 60)];
        [late setWantsLayer:YES]; [[w contentView] addSubview:late];
        [[late layer] setContents:[paper layerContentsForContentsScale:[[late layer] contentsScale]]];
        expect("layer image, active: one given its image while active is dark", at(150) >= 0 && at(150) < 0.3);
        ds_set_active(0); ds_occurrence_apply();
        expect("layer image, inactive again: its own light paper", at(30) > 0.85 && at(150) > 0.85);
        [w close];
    }
    @autoreleasepool {
        /* Messages' sign-in art: grey art in a white glow, made to engrave on
           a light pane (dm.occurrence.image-art.v1, how "unglow"); and Internet
           Accounts' provider logos, dark marks beside coloured ones, the image
           on a child of the listed view (how "ink") */
        NSImage *glow = [[NSImage alloc] initWithSize:NSMakeSize(60, 60)];
        [glow lockFocus];
        [[NSColor colorWithCalibratedWhite:1 alpha:0.35] set];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(5, 5, 50, 50)] fill];
        [[NSColor colorWithCalibratedWhite:0.6 alpha:1] set];
        NSRectFillUsingOperation(NSMakeRect(20, 20, 20, 20), NSCompositeCopy);
        [glow unlockFocus];
        NSImage *logo = [[NSImage alloc] initWithSize:NSMakeSize(60, 60)];
        [logo lockFocus];
        [[NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:1] set]; NSRectFill(NSMakeRect(0, 0, 30, 60));
        [[NSColor colorWithCalibratedRed:0 green:112/255.0 blue:197/255.0 alpha:1] set]; NSRectFill(NSMakeRect(30, 0, 30, 60));
        [logo unlockFocus];
        Class art = objc_allocateClassPair([NSView class], "ITArtView", 0), host = objc_allocateClassPair([NSView class], "ITLogoHost", 0),
              liv = objc_allocateClassPair([NSImageView class], "ITLayerLogoView", 0);
        objc_registerClassPair(art); objc_registerClassPair(host); objc_registerClassPair(liv);
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.image-art.v1": @[ @{ @"class": @"ITArtView", @"how": @"unglow" },
                                                                         @{ @"class": @"ITLogoHost", @"how": @"ink" },
                                                                         @{ @"class": @"ITLayerLogoView", @"how": @"ink" },
                                                                         @{ @"class": @"NoSuchView", @"how": @"ink" } ] });
        ds_params_load();
        ds_occurrence_install();
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 400, 240, 60) styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        [w setReleasedWhenClosed:NO];
        [[w contentView] setWantsLayer:YES];
        CGColorRef pane = CGColorCreateGenericGray(0.2, 1);
        [[[w contentView] layer] setBackgroundColor:pane]; CGColorRelease(pane);
        NSView *listed = [[art alloc] initWithFrame:NSMakeRect(0, 0, 60, 60)], *other = [[NSView alloc] initWithFrame:NSMakeRect(60, 0, 60, 60)];
        NSView *lh = [[host alloc] initWithFrame:NSMakeRect(120, 0, 60, 60)], *mark = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 60, 60)];
        [[w contentView] addSubview:lh]; [lh addSubview:mark];
        for (NSView *v in @[ listed, other ]) { [v setWantsLayer:YES]; [[w contentView] addSubview:v]; }
        [mark setWantsLayer:YES];
        for (NSView *v in @[ listed, other ]) [[v layer] setContents:[glow layerContentsForContentsScale:[[v layer] contentsScale]]];
        [[mark layer] setContents:[logo layerContentsForContentsScale:[[mark layer] contentsScale]]];
        /* Internet Accounts' own: a layer-backed image view, listed */
        NSImageView *iv = [[liv alloc] initWithFrame:NSMakeRect(180, 0, 60, 60)];
        [iv setImageScaling:NSImageScaleAxesIndependently]; [iv setImage:logo]; [[w contentView] addSubview:iv];
        [w orderFront:nil];
        CGFloat (^at)(CGFloat) = ^CGFloat(CGFloat x) {
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
            NSBitmapImageRep *r = it_grab(w);
            if (!r) return -1;
            return lum([r colorAtX:(NSInteger)(x / 240 * r.pixelsWide) y:r.pixelsHigh / 2]); };
        CGFloat blue = at(165), art0 = at(30);
        printf("  inactive: glow %.2f art %.2f mark %.2f blue %.2f\n", at(8), at(30), at(135), blue);
        expect("layer art, inactive: the glow shows on the dark pane", at(8) > 0.4);
        expect("layer art, inactive: a dark mark is dark", at(135) >= 0 && at(135) < 0.1);
        ds_set_active(1); ds_occurrence_apply();
        printf("  active:   glow %.2f (pane %.2f) art %.2f mark %.2f blue %.2f, unlisted glow %.2f\n", at(8), at(2), at(30), at(135), at(165), at(68));
        expect("layer art, active: the glow is gone (the pane shows)", at(2) >= 0 && fabs(at(8) - at(2)) < 0.03);
        expect("layer art, active: ... the art is lifted, a little", at(30) > art0 + 0.03 && at(30) < art0 + 0.09);
        expect("layer art, active: an unlisted view's glow stays", at(68) > 0.4);
        expect("layer art, active: a dark mark is white", at(135) > 0.9);
        expect("layer art, active: ... a coloured one is kept", fabs(at(165) - blue) < 0.05);
        printf("  active:   a listed layer-backed image view's mark %.2f, its blue %.2f\n", at(195), at(225));
        expect("layer art, active: a layer-backed image view's dark mark is white", at(195) > 0.9 && fabs(at(225) - blue) < 0.05);
        ds_set_active(0); ds_occurrence_apply();
        expect("layer art, inactive again: the glow, the dark mark", at(8) > 0.4 && at(135) >= 0 && at(135) < 0.1);
        [w close];
        /* Mail's account chooser: the same logos, drawn (IAClickableImageView,
           not layer-backed) */
        Class drawn = objc_allocateClassPair([NSImageView class], "ITDrawnLogoView", 0);
        objc_registerClassPair(drawn);
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.image-art.v1": @[ @{ @"class": @"ITDrawnLogoView", @"how": @"ink" } ] });
        ds_params_load();
        ds_occurrence_install();
        NSWindow *dw = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 500, 120, 60) styleMask:NSBorderlessWindowMask
                                                     backing:NSBackingStoreBuffered defer:NO];
        [dw setReleasedWhenClosed:NO];
        [dw setBackgroundColor:[NSColor colorWithCalibratedWhite:0.5 alpha:1]];
        /* as Mail's: not scaled, at the left (its cell's image rect is the
           whole view); a 20x20 logo in a 40x60 view, the rest clear */
        NSImage *small = [[NSImage alloc] initWithSize:NSMakeSize(20, 20)];
        [small lockFocus];
        [[NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:1] set]; NSRectFill(NSMakeRect(0, 0, 10, 20));
        [[NSColor colorWithCalibratedRed:0 green:112/255.0 blue:197/255.0 alpha:1] set]; NSRectFill(NSMakeRect(10, 0, 10, 20));
        [small unlockFocus];
        NSImageView *dl = [[drawn alloc] initWithFrame:NSMakeRect(0, 0, 40, 60)], *du = [[NSImageView alloc] initWithFrame:NSMakeRect(60, 0, 40, 60)];
        for (NSImageView *v in @[ dl, du ]) {
            [v setImageScaling:NSImageScaleNone]; [v setImageAlignment:NSImageAlignLeft]; [v setImage:small]; [[dw contentView] addSubview:v]; }
        CGFloat (^row)(CGFloat, CGFloat) = ^CGFloat(CGFloat x, CGFloat y) {
            NSBitmapImageRep *r = it_grab(dw);
            return r ? lum([r colorAtX:(NSInteger)(x / 120 * r.pixelsWide) y:(NSInteger)(y / 60 * r.pixelsHigh)]) : -1; };
        [dw orderFront:nil];
        CGFloat (^dat)(CGFloat) = ^CGFloat(CGFloat x) {
            [[dw contentView] setNeedsDisplay:YES];
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
            NSBitmapImageRep *r = it_grab(dw);
            if (!r) return -1;
            return lum([r colorAtX:(NSInteger)(x / 120 * r.pixelsWide) y:r.pixelsHigh / 2]); };
        CGFloat dblue = dat(15);
        expect("drawn art, inactive: a dark mark is dark", dat(5) >= 0 && dat(5) < 0.1);
        ds_set_active(1); ds_occurrence_apply();
        printf("  drawn, active: mark %.2f blue %.2f (was %.2f), unlisted mark %.2f\n", dat(5), dat(15), dblue, dat(65));
        expect("drawn art, active: a dark mark is white", dat(5) > 0.9);
        expect("drawn art, active: ... a coloured one is kept", fabs(dat(15) - dblue) < 0.05);
        expect("drawn art, active: an unlisted view's stays dark", dat(65) >= 0 && dat(65) < 0.1);
        CGFloat bg = row(110, 30);
        printf("  drawn, active: above the logo %.2f, right of it %.2f (the window %.2f)\n", row(5, 10), row(30, 30), bg);
        expect("drawn art, active: ... its own size, where the view puts it", fabs(row(5, 10) - bg) < 0.05 && fabs(row(30, 30) - bg) < 0.05);
        ds_set_active(0); ds_occurrence_apply();
        expect("drawn art, inactive again: the dark mark", dat(5) >= 0 && dat(5) < 0.1);
        [dw close];
    }
    @autoreleasepool {
        /* Reminders' headings: the same text several times, white highlights
           round one that masks the colour's gradient */
        Class lpc = objc_allocateClassPair([NSView class], "ITLetterpressView", 0);
        objc_registerClassPair(lpc);
        NSView *(^heading)(void) = ^NSView *{
            NSView *v = [[lpc alloc] initWithFrame:NSMakeRect(0, 0, 100, 30)];
            [v setLayer:[CALayer layer]]; [v setWantsLayer:YES];
            CATextLayer *hi = [CATextLayer layer], *fill = [CATextLayer layer];
            hi.string = @"Heading"; fill.string = @"Heading";
            CAGradientLayer *g = [CAGradientLayer layer];
            CGColorRef red = CGColorCreateGenericRGB(0.55, 0.05, 0.10, 1);
            g.colors = @[ (id)red, (id)red ]; CGColorRelease(red);
            [fill addSublayer:g];
            [v.layer addSublayer:hi]; [v.layer addSublayer:fill];
            return v; };
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.letterpress.v1": @[ @{ @"class": @"NoSuchView" }, @{ @"class": @"ITLetterpressView" } ] });
        ds_params_load();
        ds_occurrence_install();
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 300, 200, 60) styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        [w setReleasedWhenClosed:NO];
        NSView *h = heading();
        [[w contentView] addSubview:h];
        CALayer *hi = h.layer.sublayers[0], *fill = h.layer.sublayers[1];
        expect("letterpress, inactive: all its text shows", !hi.hidden && !fill.hidden);
        ds_set_active(1); ds_occurrence_apply();
        expect("letterpress, active: the highlight is hidden", hi.hidden);
        expect("letterpress, active: ... the gradient's text shows", !fill.hidden);
        CGFloat (^red0)(CALayer *) = ^CGFloat(CALayer *f) {
            CGColorRef c = (CGColorRef)[[(CAGradientLayer *)f.sublayers[0] colors] objectAtIndex:0];
            return CGColorGetComponents(c)[0]; };
        expect("letterpress, active: ... its dark red lighter", red0(fill) > 0.7);
        NSView *late = heading();
        [[w contentView] addSubview:late];   /* made while active: hidden as it joins the window */
        expect("letterpress, active: one joining the window is done too", [late.layer.sublayers[0] isHidden] && ![late.layer.sublayers[1] isHidden]);
        ds_set_active(0); ds_occurrence_apply();
        expect("letterpress, inactive again: all its text shows", !hi.hidden && !fill.hidden && ![late.layer.sublayers[0] isHidden]);
        expect("letterpress, inactive again: ... its own red", fabs(red0(fill) - 0.55) < 0.01);
        [w close];
    }
    @autoreleasepool {
        g_light_art = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)]; g_dark_art = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
        Class tc = objc_allocateClassPair([NSView class], "ITTwinScroller", 0);
        class_addMethod(tc, @selector(initIsDark:), (IMP)tw_init, "@20@0:8c16");
        class_addMethod(tc, @selector(isDark), (IMP)tw_isdark, "c16@0:8");
        for (unsigned i = 0; i < 7; i++) {
            NSString *n = [NSString stringWithUTF8String:g_twp[i]];
            class_addMethod(tc, NSSelectorFromString(n), (IMP)tw_get, "@16@0:8");
            NSString *set = [NSString stringWithFormat:@"set%@%@:", [[n substringToIndex:1] uppercaseString], [n substringFromIndex:1]];
            class_addMethod(tc, NSSelectorFromString(set), (IMP)tw_set, "v24@0:8@16");
        }
        objc_registerClassPair(tc);
        ds_params_reset();
        it_fixes("it_occurrence", @{ @"dm.occurrence.dark-twin.v1": @[ @{ @"class": @"ITTwinScroller" } ] });
        ds_params_load();
        ds_occurrence_install();
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 300, 60, 60) styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        [w setReleasedWhenClosed:NO];
        id light = [[tc alloc] initIsDark:NO], dark = [[tc alloc] initIsDark:YES];
        [[w contentView] addSubview:light]; [[w contentView] addSubview:dark];
        expect("dark twin, inactive: a light one's own art", [light performSelector:@selector(knobMid)] == g_light_art);
        ds_set_active(1); ds_occurrence_apply();
        expect("dark twin, active: a light one takes the dark art", [light performSelector:@selector(trackImage)] == g_dark_art
               && [light performSelector:@selector(knobBotRollover)] == g_dark_art);
        expect("dark twin, active: ... still itself (not dark)", ![[light valueForKey:@"isDark"] boolValue]);
        id late = [[tc alloc] initIsDark:NO];
        expect("dark twin, active: one made light while active takes it too", [late performSelector:@selector(knobTop)] == g_dark_art);
        ds_set_active(0); ds_occurrence_apply();
        expect("dark twin, inactive again: its own light art", [light performSelector:@selector(trackImage)] == g_light_art
               && [light performSelector:@selector(knobBotRollover)] == g_light_art);
        expect("dark twin, inactive again: a dark one's untouched", [dark performSelector:@selector(knobMid)] == g_dark_art);
        [w close];
    }
    puts(g_fail ? "OCCURRENCE FAIL" : "OCCURRENCE OK");
    return g_fail;
}
