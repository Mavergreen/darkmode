#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/runtime.h>
#include "ds_layerbg.h"
#include "ds_paint.h"

/* Integration test for ds_layerbg. Stands in for Calendar's CalUI views
   (layer-backed views whose code sets fixed light layer backgrounds) with
   classes of those names built at runtime. Last line: LAYERBG OK / LAYERBG FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
/* the layer background's grey (mean of its RGB, or its grey), -1 if none */
static CGFloat lum(NSView *v) {
    CGColorRef c = v.layer.backgroundColor;
    if (!c) return -1;
    size_t n = CGColorGetNumberOfComponents(c);
    const CGFloat *k = CGColorGetComponents(c);
    return n >= 3 ? (k[0] + k[1] + k[2]) / 3 : k[0];
}
static NSView *layered(Class k, NSWindow *w) {
    NSView *v = [[k alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [v setWantsLayer:YES];
    [[w contentView] addSubview:v];
    return v;
}
static CGColorRef white(void) { return CGColorCreateGenericRGB(1, 1, 1, 1); }

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Class cal = objc_allocateClassPair([NSView class], "CalUILayerBackedView", 0);
        objc_registerClassPair(cal);
        Class sub = objc_allocateClassPair(cal, "XYZCalendarCell", 0);   /* only a superclass is CalUI */
        objc_registerClassPair(sub);
        /* the split view behind Calendar's panes (white where a pane leaves a gap) */
        Class split = objc_allocateClassPair([NSView class], "CalAnimatedSplitView", 0);
        objc_registerClassPair(split);
        /* Mail's: the white pane when no message is selected, and the list's
           sort bar (0.941) with its divider, a sublayer of its own (0.878) */
        Class nosel = objc_allocateClassPair([NSView class], "NoSelectionPlaceholderView", 0);
        objc_registerClassPair(nosel);
        Class sortbar = objc_allocateClassPair([NSView class], "RichMessageListSortView", 0);
        objc_registerClassPair(sortbar);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        [[w contentView] setWantsLayer:YES];

        NSView *early = layered(cal, w);   /* painted before the hook exists */
        early.layer.backgroundColor = white();
        ds_layerbg_install();
        NSView *cell = layered(cal, w), *derived = layered(sub, w), *plain = layered([NSView class], w);
        NSView *grey = layered(cal, w), *dark = layered(cal, w), *backdrop = layered(split, w);
        backdrop.layer.backgroundColor = white();
        cell.layer.backgroundColor = white();
        derived.layer.backgroundColor = white();
        plain.layer.backgroundColor = white();
        grey.layer.backgroundColor = CGColorCreateGenericGray(0.831, 1);
        dark.layer.backgroundColor = CGColorCreateGenericGray(0.1, 1);
        NSView *pane = layered(nosel, w), *sort = layered(sortbar, w);
        pane.layer.backgroundColor = white();
        sort.layer.backgroundColor = CGColorCreateGenericGray(0.941, 1);
        CALayer *divider = [CALayer layer];
        divider.backgroundColor = CGColorCreateGenericGray(0.878, 1);
        [sort.layer addSublayer:divider];
        expect("light: a CalUI layer keeps its white", lum(cell) == 1);

        ds_set_active(1);
        ds_layerbg_apply();
        expect("dark: a CalUI layer's white comes back dark", lum(cell) >= 0 && lum(cell) < 0.25);
        expect("dark: a subclass of a CalUI view is darkened too", lum(derived) >= 0 && lum(derived) < 0.25);
        expect("dark: Calendar's split view backdrop is darkened", lum(backdrop) >= 0 && lum(backdrop) < 0.25);
        expect("dark: a layer painted before install is darkened", lum(early) >= 0 && lum(early) < 0.25);
        expect("dark: a light grey (grid line) is darker than mid-grey", lum(grey) >= 0 && lum(grey) < 0.4);
        expect("dark: a grid-line grey stays lighter than the cell", lum(grey) > lum(cell));
        expect("dark: an already-dark colour is left alone", fabs(lum(dark) - 0.1) < 0.001);
        expect("dark: a plain NSView's layer is untouched", lum(plain) == 1);
        expect("dark: Mail's no-selection pane is darkened", lum(pane) >= 0 && lum(pane) < 0.25);
        expect("dark: Mail's sort bar is darkened", lum(sort) >= 0 && lum(sort) < 0.25);
        CGFloat dl = -1; { const CGFloat *k = CGColorGetComponents(divider.backgroundColor); dl = CGColorGetNumberOfComponents(divider.backgroundColor) >= 3 ? (k[0]+k[1]+k[2])/3 : k[0]; }
        expect("dark: the sort bar's divider sublayer is darkened", dl < 0.4);
        /* a grey's dark counterpart is a display colour, as the palette's
           are: device RGB, not Generic (which shows lighter: 0.27 for 0.21) */
        { CGColorSpaceRef dev = CGColorSpaceCreateDeviceRGB();
          expect("dark: a grey comes back in device RGB", CFEqual(CGColorGetColorSpace(grey.layer.backgroundColor), dev));
          CGColorSpaceRelease(dev); }
        cell.layer.backgroundColor = white();   /* the app repaints while dark */
        expect("dark: the app's white, set again, comes back dark", lum(cell) >= 0 && lum(cell) < 0.25);

        ds_set_active(0);
        ds_layerbg_apply();
        expect("light again: the white is restored exactly", lum(cell) == 1);
        expect("light again: the early layer's white is restored", lum(early) == 1);
        expect("light again: the subclass's white is restored", lum(derived) == 1);
        expect("light again: the backdrop's white is restored", lum(backdrop) == 1);
        expect("light again: the grid-line grey is restored", fabs(lum(grey) - 0.831) < 0.001);
        expect("light again: Mail's pane is white", lum(pane) == 1);
        { const CGFloat *k = CGColorGetComponents(divider.backgroundColor); expect("light again: the divider is restored", fabs(k[0] - 0.878) < 0.001); }
        ds_set_active(1);
        ds_layerbg_apply();
        expect("dark twice: still dark (the original is kept, not re-darkened)", lum(cell) >= 0 && lum(cell) < 0.25);
    }
    printf("%s\n", g_fail ? "LAYERBG FAIL" : "LAYERBG OK");
    return g_fail;
}
