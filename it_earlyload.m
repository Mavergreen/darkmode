#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include "ds_toggle.h"

/* Early load (MIP's load point): MIP loads bundles on the main thread inside
   -[NSApplication init], before any window exists and before the run loop
   turns. In some apps (iTunes 11) it loads them sooner, from its own
   initializer, before NSApp exists: `it_earlyload <dylib> before-nsapp`
   loads the payload there, and the payload must wait for -[NSApplication
   init] and still be dark by the first frame.
   In dark mode, the first frame an app draws must already be dark; a
   payload that waits for the main queue lets that frame draw light.

   Simulated by loading darkmode.dylib right after -[NSApplication init]
   returns. The mode file is written directly (no notification, so other
   processes are not told) and restored afterwards.
   Last line: EARLYLOAD OK / EARLYLOAD FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

static const char *g_dylib;
static void *g_handle;
static id (*orig_init)(id, SEL);
static id init_then_load(id self, SEL _cmd) {
    self = orig_init(self, _cmd);
    g_handle = dlopen(g_dylib, RTLD_NOW);
    return self;
}

static char *read_file(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) return NULL;
    char *buf = calloc(1, 64);
    fread(buf, 1, 63, f);
    fclose(f);
    return buf;
}
static int write_file(const char *path, const char *s) {
    FILE *f = fopen(path, "w");
    if (!f) return -1;
    fputs(s, f);
    return fclose(f);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        g_dylib = argc > 1 ? argv[1] : "./darkmode.dylib";
        char *saved = read_file(DM_MODE_FILE);
        if (write_file(DM_MODE_FILE, "dark\n") != 0) {
            printf("cannot write %s\nEARLYLOAD FAIL\n", DM_MODE_FILE);
            return 1;
        }

        int before = argc > 2 && !strcmp(argv[2], "before-nsapp");
        if (before) {
            g_handle = dlopen(g_dylib, RTLD_NOW);
            expect("payload loaded before NSApp exists", g_handle != NULL && NSApp == nil);
            [NSApplication sharedApplication];
        } else {
            Method m = class_getInstanceMethod([NSApplication class], @selector(init));
            orig_init = (id (*)(id, SEL))method_setImplementation(m, (IMP)init_then_load);
            [NSApplication sharedApplication];
            expect("payload loaded during -[NSApplication init]", g_handle != NULL);
        }

        /* No run-loop turn from here on: this is the app's first frame. */
        int (*is_active)(void) = g_handle ? (int (*)(void))dlsym(g_handle, "ds_is_active") : NULL;
        expect("dark before the run loop turns", is_active && is_active());

        NSRect fr = NSMakeRect(0, 0, 200, 100);
        NSTextView *tv = [[NSTextView alloc] initWithFrame:fr];
        tv.string = @"first frame";
        NSWindow *w = [[NSWindow alloc] initWithContentRect:fr styleMask:NSBorderlessWindowMask
                                                    backing:NSBackingStoreBuffered defer:NO];
        [w setContentView:tv];
        NSBitmapImageRep *r = [tv bitmapImageRepForCachingDisplayInRect:tv.bounds];
        [tv cacheDisplayInRect:tv.bounds toBitmapImageRep:r];
        NSColor *c = [[r colorAtX:r.pixelsWide - 5 y:r.pixelsHigh - 5] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        CGFloat page = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
        printf("  first-frame page luminance = %.3f\n", page);
        expect("first frame: text view page is dark", page < 0.3);

        write_file(DM_MODE_FILE, saved ? saved : "light\n");
    }
    printf("EARLYLOAD %s\n", g_fail ? "FAIL" : "OK");
    return g_fail;
}
