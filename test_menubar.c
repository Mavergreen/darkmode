/* Unit test of dm.menubar.v1's pure parts (ds_menubar.c): the filter it sends
   Window Server, and which title fills it lightens. Builds on the host and the VM.
   Last line: MENUBAR-UNIT OK / MENUBAR-UNIT FAIL. */
#include "ds_menubar.h"
#include <stdio.h>

static int g_fail;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
/* kCGMenuBarFilterKey's value on 10.9 (CoreGraphics; read on the VM) */
#define KEY CFSTR("menuBarFilter")

static CFDictionaryRef global_with(CFTypeRef filter) {
    const void *k[] = { KEY, CFSTR("other") }, *v[] = { filter, CFSTR("kept") };
    return CFDictionaryCreate(NULL, k, v, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}
static int vec_is(CFDictionaryRef f, CFStringRef key, const double *want, CFIndex n) {
    CFArrayRef a = f ? CFDictionaryGetValue(f, key) : NULL;
    if (!a || CFGetTypeID(a) != CFArrayGetTypeID() || CFArrayGetCount(a) != n) return 0;
    for (CFIndex i = 0; i < n; i++) {
        double d; CFNumberRef num = CFArrayGetValueAtIndex(a, i);
        if (CFGetTypeID(num) != CFNumberGetTypeID() || !CFNumberGetValue(num, kCFNumberDoubleType, &d)) return 0;
        if (d < want[i] - 1e-6 || d > want[i] + 1e-6) return 0;
    }
    return 1;
}
static int is_dark_filter(CFDictionaryRef g) {
    CFDictionaryRef f = g ? CFDictionaryGetValue(g, KEY) : NULL;
    if (!f || CFGetTypeID(f) != CFDictionaryGetTypeID()) return 0;
    return vec_is(f, CFSTR("inputBarWhiteParams"), ds_menubar_white, 2)
        && vec_is(f, CFSTR("inputBarColor"), ds_menubar_bar, 4)
        && vec_is(f, CFSTR("inputAppleBlackParams"), ds_menubar_black, 2)
        && CFEqual(CFDictionaryGetValue(g, CFSTR("other")), CFSTR("kept"));
}

int main(void) {
    CFDictionaryRef g = global_with(kCFBooleanTrue), r;

    r = ds_menubar_global(g, 1);
    expect("dark replaces the filter", is_dark_filter(r));
    if (r) CFRelease(r);
    expect("light passes", ds_menubar_global(g, 0) == NULL);
    CFRelease(g);

    const void *ok_k[] = { CFSTR("inputBarColor") }, *ok_v[] = { CFSTR("theirs") };
    CFDictionaryRef theirs = CFDictionaryCreate(NULL, ok_k, ok_v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    g = global_with(theirs);
    r = ds_menubar_global(g, 1);
    expect("an app's own filter: dark gives ours", is_dark_filter(r));
    if (r) CFRelease(r);
    expect("an app's own filter: light passes theirs", ds_menubar_global(g, 0) == NULL);
    CFRelease(g); CFRelease(theirs);

    /* the user turned translucency off: the bar is the app's own drawing */
    g = global_with(kCFBooleanFalse);
    expect("translucency off: false passes", ds_menubar_global(g, 1) == NULL);
    CFRelease(g);

    const void *nk[] = { CFSTR("other") }, *nv[] = { CFSTR("kept") };
    g = CFDictionaryCreate(NULL, nk, nv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    expect("no filter key passes", ds_menubar_global(g, 1) == NULL);
    CFRelease(g);
    expect("no global passes", ds_menubar_global(NULL, 1) == NULL);

    CGFloat out[4] = { -1, -1, -1, -1 };
    CGFloat black[] = { 0, 1 };
    expect("black fill", ds_menubar_title_fill(kCGColorSpaceModelMonochrome, black, 2, out) && out[0] > 0.9 && out[1] > 0.9 && out[2] > 0.9 && out[3] == 1);
    CGFloat greyish[] = { 0.3, 0.55 };   /* illustrative: a disabled title's real fill is not measured yet */
    expect("grey fill", ds_menubar_title_fill(kCGColorSpaceModelMonochrome, greyish, 2, out) && out[0] > 0.6 && out[3] == (CGFloat)0.55);
    CGFloat rgbblack[] = { 0, 0, 0, 0.4 };
    expect("rgb black fill", ds_menubar_title_fill(kCGColorSpaceModelRGB, rgbblack, 4, out) && out[0] > 0.9 && out[3] == (CGFloat)0.4);
    CGFloat white[] = { 1, 1 };
    expect("white fill passes", !ds_menubar_title_fill(kCGColorSpaceModelMonochrome, white, 2, out));
    CGFloat blue[] = { 0.2, 0.4, 0.9, 1 };
    expect("selection blue passes", !ds_menubar_title_fill(kCGColorSpaceModelRGB, blue, 4, out));
    CGFloat odd[] = { 0, 0, 0 };
    expect("three components pass", !ds_menubar_title_fill(kCGColorSpaceModelRGB, odd, 3, out));
    CGFloat lab[] = { 0.2, 0.2, 0.2, 1 };   /* Lab+alpha has four components too: not an RGB grey */
    expect("a Lab colour passes", !ds_menubar_title_fill(kCGColorSpaceModelLab, lab, 4, out));
    expect("a CMYK colour passes", !ds_menubar_title_fill(kCGColorSpaceModelCMYK, black, 2, out));

    puts(g_fail ? "MENUBAR-UNIT FAIL" : "MENUBAR-UNIT OK");
    return g_fail;
}
