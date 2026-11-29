#import <Cocoa/Cocoa.h>
#include "it_grab.h"
#include <dlfcn.h>

/* Integration test: window titles as they appear on screen, with the whole
   payload. A textured window (Mail, Keychain Access, Finder) draws its title
   with its frame's title cell's attributes, and that cell's style is
   "raised": CoreUI's embossed text, which washes the light title colour out
   to a grey barely off the dark bar. Captured from the window server.
   Last line: TITLETEXT OK / TITLETEXT FAIL. Usage: it_titletext [dylib] */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static void settle(NSWindow *w) {
    [[[w contentView] superview] setNeedsDisplay:YES];
    [w display];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
}
/* the brightest and darkest grey over the title, centred in the title bar */
static void title_range(NSWindow *w, CGFloat *lo, CGFloat *hi) {
    NSBitmapImageRep *r = it_grab(w);
    if (!r) { g_fail = 1; *lo = 1; *hi = 0; return; }
    CGFloat k = r.pixelsWide / NSWidth([w frame]);
    NSInteger cx = r.pixelsWide / 2;
    *lo = 1; *hi = 0;
    for (NSInteger y = (NSInteger)(4 * k); y < (NSInteger)(18 * k); y++)
        for (NSInteger x = cx - (NSInteger)(25 * k); x < cx + (NSInteger)(25 * k); x++) {
            NSColor *c = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat g = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            *lo = MIN(*lo, g); *hi = MAX(*hi, g);
        }
}

/* as title_range, once the window server shows a settled picture: two
   grabs in a row the same (a grab mid-redraw once read the light bar 0.717) */
static void settled_range(NSWindow *w, CGFloat *lo, CGFloat *hi) {
    CGFloat plo = -1, phi = -1;
    for (int i = 0; i < 15; i++) {
        title_range(w, lo, hi);
        if (fabs(*lo - plo) < 0.005 && fabs(*hi - phi) < 0.005) return;
        plo = *lo; phi = *hi;
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    }
}

/* a window that draws as the key window's, as the app in front does: a test
   run over ssh cannot make one key (a window that is not key has a dim title,
   gates/catalogue.m window.*) */
@interface ActiveWindow : NSWindow @end
@implementation ActiveWindow
- (BOOL)isKeyWindow { return YES; }
- (BOOL)isMainWindow { return YES; }
- (BOOL)_hasActiveAppearance { return YES; }
@end

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nTITLETEXT FAIL\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    if (!act || !deact) { printf("missing payload symbols\nTITLETEXT FAIL\n"); return 1; }
    /* the payload applies the machine's mode on its first run-loop turn: let
       that pass, so it does not undo ours */
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    deact();

    NSWindow *w = [[ActiveWindow alloc] initWithContentRect:NSMakeRect(200, 200, 400, 120)
        styleMask:NSTitledWindowMask | NSTexturedBackgroundWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w setTitle:@"MMMMM"];
    [w orderFront:nil];
    id cell = [[[w contentView] superview] performSelector:@selector(titleCell)];
    NSBackgroundStyle own = [cell backgroundStyle];
    CGFloat lo, hi;

    act(); settle(w);
    settled_range(w, &lo, &hi);
    printf("  dark:  title %.3f on %.3f\n", hi, lo);
    expect("dark: a textured window's title is light on its dark bar", lo < 0.3 && hi > 0.75);
    expect("dark: ... its title cell keeps its own style", [cell backgroundStyle] == own);

    deact(); settle(w);
    settled_range(w, &lo, &hi);
    printf("  light: title %.3f on %.3f\n", lo, hi);
    expect("light again: dark title on the light bar", hi > 0.8 && lo < 0.7);
    [w close];
}
    puts(g_fail ? "TITLETEXT FAIL" : "TITLETEXT OK");
    return g_fail;
}
