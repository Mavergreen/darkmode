#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#include <objc/message.h>
#include "ds_iconview.h"
#include "ds_paint.h"

/* Integration test for ds_iconview (Finder's icon view is an
   IKImageBrowserView with IKIconCell titles). Checks: the browser background
   goes dark when active, whether set before or after activation; a folder's
   own non-white background is kept; light mode restores white; icon titles
   turn light when active and stay as they were when not.
   Last line: ICONVIEW OK / ICONVIEW FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-56s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static CGFloat lum(NSColor *c) {
    c = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    return c ? (c.redComponent + c.greenComponent + c.blueComponent) / 3 : -1;
}
static NSString *const kBG = @"IKImageBrowserBackgroundColorKey";
/* The background ImageKit draws with (its own RGBA, which both the attribute
   key and the private RGBA setter update). */
static CGFloat bg(IKImageBrowserView *v) {
    float r = -1, g = -1, b = -1, a = -1;
    ((void (*)(id, SEL, float *, float *, float *, float *))objc_msgSend)(v,
        NSSelectorFromString(@"backgroundRed:green:blue:alpha:"), &r, &g, &b, &a);
    return (r + g + b) / 3;
}

/* -[IKIconCell titleAttributesForSettings:clip:] takes a pointer to
   {float; id; six 1-bit flags}; zeroed is "plain, unselected". A cell
   answers only once it belongs to a browser view (nil otherwise). */
typedef struct { float f; id o; unsigned char bits; } title_settings;
static CGFloat title_lum(IKImageBrowserView *parent) {
    Class k = NSClassFromString(@"IKIconCell");
    if (!k) return -1;
    id cell = [[k alloc] init];
    [cell performSelector:@selector(setImageBrowserView:) withObject:parent];
    [cell performSelector:@selector(setParent:) withObject:parent];
    title_settings s; memset(&s, 0, sizeof s);
    NSDictionary *a = ((id (*)(id, SEL, void *, char))objc_msgSend)(cell,
        NSSelectorFromString(@"titleAttributesForSettings:clip:"), &s, 0);
    return lum(a[NSForegroundColorAttributeName]);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSRect fr = NSMakeRect(0, 0, 300, 200);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:fr styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        IKImageBrowserView *early = [[IKImageBrowserView alloc] initWithFrame:fr];
        [w setContentView:early];
        [early setValue:[NSColor colorWithCalibratedWhite:1 alpha:1] forKey:kBG];
        CGFloat light_title = title_lum(early);

        ds_iconview_install();
        ds_set_active(1);
        ds_iconview_apply();
        expect("existing white background goes dark on activation", bg(early) < 0.3);

        IKImageBrowserView *later = [[IKImageBrowserView alloc] initWithFrame:fr];
        [later setValue:[NSColor colorWithCalibratedWhite:1 alpha:1] forKey:kBG];
        expect("white background set while active is dark", bg(later) < 0.3);

        IKImageBrowserView *fresh = [[IKImageBrowserView alloc] initWithFrame:fr];
        NSWindow *w2 = [[NSWindow alloc] initWithContentRect:fr styleMask:NSBorderlessWindowMask
                                                     backing:NSBackingStoreBuffered defer:NO];
        [w2 setContentView:fresh];   /* default background, never set: Finder at launch */
        expect("default background of a view shown while active is dark", bg(fresh) < 0.3);

        /* Finder applies a folder's View Options through ImageKit's private
           RGBA setter, not through the attribute key. */
        IKImageBrowserView *finderish = [[IKImageBrowserView alloc] initWithFrame:fr];
        NSWindow *w3 = [[NSWindow alloc] initWithContentRect:fr styleMask:NSBorderlessWindowMask
                                                     backing:NSBackingStoreBuffered defer:NO];
        [w3 setContentView:finderish];
        ((void (*)(id, SEL, float, float, float, float))objc_msgSend)(finderish,
            NSSelectorFromString(@"_setBackgroundColorWithRed:green:blue:alpha:"), 1, 1, 1, 1);
        expect("white set through the private RGBA setter is dark", bg(finderish) < 0.3);

        IKImageBrowserView *own = [[IKImageBrowserView alloc] initWithFrame:fr];
        [own setValue:[NSColor colorWithCalibratedRed:0.6 green:0.8 blue:1 alpha:1] forKey:kBG];
        expect("a folder's own colour is kept while active",
               fabs(bg(own) - (0.6 + 0.8 + 1) / 3) < 0.06);

        expect("icon titles are light while active", title_lum(early) > 0.7);

        ds_set_active(0);
        ds_iconview_apply();
        expect("light mode restores white", bg(early) > 0.95);
        expect("light mode restores white (RGBA setter)", bg(finderish) > 0.95);
        expect("icon titles unchanged in light mode", fabs(title_lum(early) - light_title) < 0.01);
        expect("light-mode titles are dark (sanity)", light_title >= 0 && light_title < 0.3);
    }
    puts(g_fail ? "ICONVIEW FAIL" : "ICONVIEW OK");
    return g_fail;
}
