#import <Cocoa/Cocoa.h>
#include "ds_textcolor.h"
#include "ds_paint.h"

/* Headless test of the NSColor swizzle MECHANISM (standalone; may use ObjC — it
   is not the injected payload). Isolates "does ds_textcolor_install change what
   +[NSColor controlTextColor]/windowBackgroundColor return" from any in-app
   color-caching question. */

static CGFloat redc(NSColor *c) {
    NSColor *r = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    return r ? [r redComponent] : -1.0;
}

static CGFloat lum(NSColor *c) {
    NSColor *r = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    return r ? (r.redComponent + r.greenComponent + r.blueComponent) / 3 : -1.0;
}
static int g_fail;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static NSWindow *window_with(NSColor *bg) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 40, 40) styleMask:NSTitledWindowMask
                                                backing:NSBackingStoreBuffered defer:YES];
    [w setReleasedWhenClosed:NO];
    w.backgroundColor = bg;
    return w;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];   /* bring AppKit up */

        CGFloat b_text = redc([NSColor controlTextColor]);
        CGFloat b_win  = redc([NSColor windowBackgroundColor]);
        /* a nib that archived 10.9's window grey as a literal (Keychain
           Access's item window), and one with a grey of its own */
        NSColor *archived = [NSColor colorWithCalibratedWhite:232.0 / 255 alpha:1];
        NSColor *own = [NSColor colorWithCalibratedWhite:0.8 alpha:1];
        NSWindow *wa = window_with(archived), *wo = window_with(own);

        ds_textcolor_install();
        ds_set_active(1);

        /* text colours are no longer swapped (ds_syscolor resolves them while
           drawing); outside drawing they stay native */
        CGFloat a_text = redc([NSColor controlTextColor]);
        CGFloat a_win  = redc([NSColor windowBackgroundColor]);

        printf("controlTextColor    red: before=%.2f after=%.2f\n", b_text, a_text);
        printf("windowBackgroundColor red: before=%.2f after=%.2f\n", b_win, a_win);
        expect("active: windowBackgroundColor dark", a_win < 0.30);
        expect("active: text colours native outside drawing", a_text < 0.10);
        expect("active: a window with 10.9's grey as a literal is dark", lum([wa backgroundColor]) < 0.30);
        expect("active: a window with its own grey keeps it", [[wo backgroundColor] isEqual:own]);

        ds_set_active(0);
        CGFloat off_text = redc([NSColor controlTextColor]);
        expect("inactive: controlTextColor native", off_text < 0.10);
        expect("inactive: the literal grey window is its own colour again", [[wa backgroundColor] isEqual:archived]);
        puts(g_fail ? "TEXTCOLOR FAIL" : "TEXTCOLOR OK");
        return g_fail;
    }
}
