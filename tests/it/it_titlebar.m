#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include "ds_titlebar.h"
#include "ds_paint.h"
#include "ds_palette.h"

/* Integration test for ds_titlebar's layer-backed path. A layer-backed
   window (Preview, Calendar) gets its title bar from a CoreUI frame layer
   (CUITexturedWindowFrameLayer) whose sublayers hold the gradient images,
   not from CUIDraw. Checks: dark while active (flat dark background, artwork
   hidden), native again when inactive, and a live toggle reaches an
   existing window. Last line: TITLEBAR OK / TITLEBAR FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-56s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static CALayer *frame_layer(CALayer *l) {
    if ([NSStringFromClass([l class]) hasSuffix:@"WindowFrameLayer"]) return l;
    for (CALayer *s in l.sublayers) { CALayer *r = frame_layer(s); if (r) return r; }
    return nil;
}
static NSWindow *layer_backed_window(void) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 200)
        styleMask:NSTitledWindowMask | NSTexturedBackgroundWindowMask backing:NSBackingStoreBuffered defer:NO];
    [[[w contentView] superview] setWantsLayer:YES];
    [w orderFront:nil];
    [w display];
    return w;
}
/* dark: flat background below 0.3, every artwork sublayer hidden */
static int is_dark(CALayer *f) {
    if (!f || !f.backgroundColor) return 0;
    const CGFloat *c = CGColorGetComponents(f.backgroundColor);
    if (CGColorGetNumberOfComponents(f.backgroundColor) < 3 || (c[0] + c[1] + c[2]) / 3 > 0.3) return 0;
    for (CALayer *s in f.sublayers) if (!s.hidden) return 0;
    return 1;
}
/* native: CoreUI's own background (a placeholder under the artwork, red on
   10.9) and every artwork sublayer showing */
static CGColorRef g_native_bg;
static int is_native(CALayer *f) {
    if (!f || !CGColorEqualToColor(f.backgroundColor, g_native_bg)) return 0;
    for (CALayer *s in f.sublayers) if (s.hidden) return 0;
    return 1;
}
static void settle(NSWindow *w) {
    [[[w contentView] superview] setNeedsDisplay:YES];
    [w display];
    [CATransaction flush];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
}

/* a colour as it lands in a device-RGB bitmap, as the window server shows it */
static CGFloat on_device(CGColorRef c) {
    unsigned char px[4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
    CGContextSetFillColorWithColor(ctx, c);
    CGContextFillRect(ctx, CGRectMake(0, 0, 1, 1));
    CGContextRelease(ctx); CGColorSpaceRelease(cs);
    return (px[0] + px[1] + px[2]) / 3 / 255.0;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *before = layer_backed_window();
        CALayer *f0 = frame_layer([[[before contentView] superview] layer]);
        expect("a layer-backed window has a CoreUI frame layer", f0 != nil && f0.sublayers.count > 0);
        g_native_bg = CGColorRetain(f0.backgroundColor);
        expect("native before install", is_native(f0));

        ds_titlebar_install();
        ds_set_active(1);
        NSWindow *w = layer_backed_window();
        settle(w);
        expect("window opened while active has a dark title bar",
               is_dark(frame_layer([[[w contentView] superview] layer])));

        ds_titlebar_apply();
        settle(before);
        expect("existing window turns dark on activation",
               is_dark(frame_layer([[[before contentView] superview] layer])));
        /* ds_paint fills other windows' bars in device RGB: a colour from
           another space lands lighter or darker (Mail's bar showed 0.27 round
           its labels' 0.21) */
        ds_rgba win = ds_col_window();
        CGColorSpaceRef dev = CGColorSpaceCreateDeviceRGB();
        CGFloat comp[] = { win.r, win.g, win.b, 1 };
        CGColorRef painted = CGColorCreate(dev, comp);
        CGFloat bar = on_device(frame_layer([[[w contentView] superview] layer]).backgroundColor), want = on_device(painted);
        printf("  dark: layer-backed title bar %.3f, painted bars %.3f\n", bar, want);
        expect("... the same grey as other windows' title bars", fabs(bar - want) < 0.01);
        CGColorRelease(painted); CGColorSpaceRelease(dev);

        ds_set_active(0);
        ds_titlebar_apply();
        settle(w);
        expect("light mode restores the native title bar",
               is_native(frame_layer([[[w contentView] superview] layer])));
    }
    puts(g_fail ? "TITLEBAR FAIL" : "TITLEBAR OK");
    return g_fail;
}
