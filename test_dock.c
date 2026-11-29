/* Unit test of dm.dock.v1's pure part (ds_dock.c): the dark level of the
   shelf's brightness plane, and the Magic Mirror properties the window
   server is sent in each mode. Builds on the host and the VM.
   Last line: DOCK-UNIT OK / DOCK-UNIT FAIL. */
#include "ds_dock.h"
#include <stdio.h>
#include <string.h>

static int g_fail;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

#define KEY(s) CFSTR("com.apple.MagicMirror" s)
static CFDataRef plane(UInt8 v, CFIndex n) {
    UInt8 b[64];
    memset(b, v, sizeof b);
    return CFDataCreate(NULL, b, n);
}
/* the side shelf's properties, as the Dock sends them (body levels) */
static CFDictionaryRef side_props(void) {
    CFDataRef g = plane(219, 64), a = plane(179, 64), m = plane(255, 64), s = plane(38, 64);
    int w = 118;
    CFNumberRef width = CFNumberCreate(NULL, kCFNumberIntType, &w);
    const void *k[] = { KEY("Gradient"), KEY("Alpha"), KEY("Mask"), KEY("Shadow"), KEY("Width") };
    const void *v[] = { g, a, m, s, width };
    CFDictionaryRef d = CFDictionaryCreate(NULL, k, v, 5, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(g); CFRelease(a); CFRelease(m); CFRelease(s); CFRelease(width);
    return d;
}
static UInt8 first(CFDictionaryRef d, CFStringRef key) {
    CFDataRef p = CFDictionaryGetValue(d, key);
    return p && CFDataGetLength(p) ? CFDataGetBytePtr(p)[0] : 0;
}

int main(void) {
    expect("white is dark", ds_dock_dark_level(255) <= 64);
    expect("the side shelf's body is dark", ds_dock_dark_level(219) <= 56);
    expect("black stays near black", ds_dock_dark_level(0) <= 16);
    int monotonic = 1;
    for (int v = 1; v < 256; v++) if (ds_dock_dark_level((UInt8)v) < ds_dock_dark_level((UInt8)(v - 1))) monotonic = 0;
    expect("the plane's shading is kept (monotonic)", monotonic && ds_dock_dark_level(255) > ds_dock_dark_level(128));

    CFDictionaryRef d = side_props();
    CFDictionaryRef dark = ds_dock_mirror_properties(d, 1);
    expect("dark: the brightness plane is mapped dark",
           dark && first(dark, KEY("Gradient")) == ds_dock_dark_level(219)
           && CFDataGetLength(CFDictionaryGetValue(dark, KEY("Gradient"))) == 64);
    expect("dark: alpha, mask and shadow are the Dock's own",
           dark && CFEqual(CFDictionaryGetValue(dark, KEY("Alpha")), CFDictionaryGetValue(d, KEY("Alpha")))
           && CFEqual(CFDictionaryGetValue(dark, KEY("Mask")), CFDictionaryGetValue(d, KEY("Mask")))
           && CFEqual(CFDictionaryGetValue(dark, KEY("Shadow")), CFDictionaryGetValue(d, KEY("Shadow"))));
    expect("dark: every other property is kept",
           dark && CFDictionaryGetCount(dark) == CFDictionaryGetCount(d)
           && CFEqual(CFDictionaryGetValue(dark, KEY("Width")), CFDictionaryGetValue(d, KEY("Width"))));
    expect("dark: the Dock's own properties are not changed", first(d, KEY("Gradient")) == 219);
    if (dark) CFRelease(dark);

    CFDictionaryRef light = ds_dock_mirror_properties(d, 0);
    expect("light: the Dock's own properties", light && CFEqual(light, d));
    if (light) CFRelease(light);

    const void *k[] = { KEY("Alpha") };
    const void *v[] = { CFDictionaryGetValue(d, KEY("Alpha")) };
    CFDictionaryRef nogradient = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionaryRef r = ds_dock_mirror_properties(nogradient, 1);
    expect("dark, no brightness plane: the Dock's own", r && CFEqual(r, nogradient));
    if (r) CFRelease(r);
    CFRelease(nogradient);

    int n = 7;
    CFNumberRef num = CFNumberCreate(NULL, kCFNumberIntType, &n);
    const void *k2[] = { KEY("Gradient") };
    const void *v2[] = { num };
    CFDictionaryRef odd = CFDictionaryCreate(NULL, k2, v2, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    r = ds_dock_mirror_properties(odd, 1);
    expect("dark, a brightness plane that is not data: the Dock's own", r && CFEqual(r, odd));
    if (r) CFRelease(r);
    CFRelease(odd);
    r = ds_dock_mirror_properties((CFDictionaryRef)num, 1);
    expect("dark, not a dictionary: passed through", r == (CFDictionaryRef)num);
    if (r) CFRelease(r);
    CFRelease(num);
    expect("NULL: NULL", ds_dock_mirror_properties(NULL, 1) == NULL);

    CFRelease(d);
    puts(g_fail ? "DOCK-UNIT FAIL" : "DOCK-UNIT OK");
    return g_fail;
}
