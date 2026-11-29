#include "ds_statusitems.h"
#include "ds_menubar.h"
#include "ds_params.h"
#include "ds_rebind.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <objc/runtime.h>
#include <objc/message.h>

#define FIX_ID "dm.statusitems.v1"
#define GLYPH_MAX 64
#define GLYPH_ALPHA 0.25

/* the real CGContextDrawImage: once rebound, this image's own calls reach drawimage too */
static void (*g_drawimage)(CGContextRef, CGRect, CGImageRef);

/* img's pixels, unpremultiplied RGBA 0..1, into px (w*h*4); 0 if not readable or too big */
static int pixels(CGImageRef img, double *px, size_t *w, size_t *h) {
    if (!img) return 0;
    *w = CGImageGetWidth(img); *h = CGImageGetHeight(img);
    if (!*w || !*h || *w > GLYPH_MAX || *h > GLYPH_MAX) return 0;
    unsigned char raw[GLYPH_MAX * GLYPH_MAX * 4];
    memset(raw, 0, sizeof raw);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(raw, *w, *h, 8, *w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!c) return 0;
    (g_drawimage ? g_drawimage : CGContextDrawImage)(c, CGRectMake(0, 0, *w, *h), img);
    CGContextRelease(c);
    for (size_t i = 0; i < *w * *h; i++) {
        double a = raw[i * 4 + 3] / 255.0;
        px[i * 4 + 3] = a;
        for (int k = 0; k < 3; k++) px[i * 4 + k] = a > 0 ? raw[i * 4 + k] / 255.0 / a : 0;
    }
    return 1;
}

static int glyph_pixels(const double *px, size_t n) {
    int dark = 0;
    for (size_t i = 0; i < n; i++) {
        const double *p = px + i * 4;
        if (p[3] <= GLYPH_ALPHA) continue;   /* faint edges: 8-bit un-premultiplying gives them colour noise */
        double hi = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]);
        double lo = p[0] < p[1] ? (p[0] < p[2] ? p[0] : p[2]) : (p[1] < p[2] ? p[1] : p[2]);
        if (hi - lo > 0.08) return 0;
        if ((p[0] + p[1] + p[2]) / 3 < 0.6) dark = 1;
    }
    return dark;
}

int ds_statusitems_is_glyph(CGImageRef img) {
    static double px[GLYPH_MAX * GLYPH_MAX * 4];   /* main thread, or the unit test */
    size_t w, h;
    return pixels(img, px, &w, &h) && glyph_pixels(px, w * h);
}

CGImageRef ds_statusitems_glyph_mask(CGImageRef img) {
    static double px[GLYPH_MAX * GLYPH_MAX * 4];
    size_t w, h;
    if (!pixels(img, px, &w, &h) || !glyph_pixels(px, w * h)) return NULL;
    CFMutableDataRef d = CFDataCreateMutable(NULL, (CFIndex)(w * h));
    if (!d) return NULL;   /* the caller draws the image as it is */
    CFDataSetLength(d, (CFIndex)(w * h));
    UInt8 *m = CFDataGetMutableBytePtr(d);
    for (size_t i = 0; i < w * h; i++) {
        const double *p = px + i * 4;
        double v = 255 * p[3] * (1 - (p[0] + p[1] + p[2]) / 3);
        m[i] = (UInt8)(v < 0 ? 0 : v > 255 ? 255 : v + 0.5);
    }
    CGDataProviderRef dp = CGDataProviderCreateWithCFData(d);
    CFRelease(d);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGImageRef out = CGImageCreate(w, h, 8, 8, w, cs, kCGImageAlphaNone, dp, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(dp);
    return out;
}

/* ---- state */
static int g_installed, g_dark, g_status_process;
static IMP g_style, g_interior_style;

static int app_is(const char *want) {
    const char *env = getenv("DM_FIXES_APP");
    if (env) return !strcmp(env, want);
    CFBundleRef main = CFBundleGetMainBundle();
    CFStringRef id = main ? CFBundleGetIdentifier(main) : NULL;
    char buf[256];
    return id && CFStringGetCString(id, buf, sizeof buf, kCFStringEncodingUTF8) && !strcmp(buf, want);
}

/* objc_msgSend, typed per use */
#define SEND(ret, obj, sel) ((ret (*)(id, SEL))objc_msgSend)((id)(obj), sel_registerName(sel))

/* Is `c` the context of a status-bar window's drawing right now? The view
   AppKit has focused is in an NSStatusBarWindow, and the current graphics
   context's port is `c`. Main thread only. */
static Class g_gc, g_view, g_sbw;   /* looked up once, at install */
static int in_status_window(CGContextRef c) {
    if (!c || !pthread_main_np()) return 0;
    Class gc = g_gc, view = g_view, sbw = g_sbw;
    if (!gc || !view || !sbw) return 0;
    id cur = SEND(id, gc, "currentContext");
    if (!cur || SEND(void *, cur, "graphicsPort") != (void *)c) return 0;
    id focus = SEND(id, view, "focusView");
    id win = focus ? SEND(id, focus, "window") : nil;
    return win && ((BOOL (*)(id, SEL, Class))objc_msgSend)(win, sel_registerName("isKindOfClass:"), sbw);
}

int ds_statusitems_fill(CGContextRef c, CGColorRef col) {
    if (!g_installed || !g_dark || !g_status_process || !col || !in_status_window(c)) return 0;
    CGFloat out[4];
    const CGFloat *k = CGColorGetComponents(col);
    if (!k || !ds_menubar_title_fill(CGColorSpaceGetModel(CGColorGetColorSpace(col)), k, CGColorGetNumberOfComponents(col), out)) return 0;
    CGContextSetRGBFillColor(c, out[0], out[1], out[2], out[3]);
    return 1;
}

/* Time Machine's hands: a black or grey stroke, light like the fills */
static void (*g_setstroke)(CGContextRef, CGColorRef);
static void setstroke(CGContextRef c, CGColorRef col) {
    if (g_dark && col && in_status_window(c)) {
        CGFloat out[4];
        const CGFloat *k = CGColorGetComponents(col);
        if (k && ds_menubar_title_fill(CGColorSpaceGetModel(CGColorGetColorSpace(col)), k, CGColorGetNumberOfComponents(col), out)) {
            CGContextSetRGBStrokeColor(c, out[0], out[1], out[2], out[3]);
            return;
        }
    }
    g_setstroke(c, col);
}

static void drawimage(CGContextRef c, CGRect r, CGImageRef img) {
    CGImageRef mask = g_dark && in_status_window(c) ? ds_statusitems_glyph_mask(img) : NULL;
    if (mask) {
        CGContextSaveGState(c);
        CGContextClipToMask(c, r, mask);
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillRect(c, r);
        CGContextRestoreGState(c);
        CGImageRelease(mask);
        return;
    }
    g_drawimage(c, r, img);
}

static long style(id self, SEL s) { return g_dark ? 1 /* NSBackgroundStyleDark */ : ((long (*)(id, SEL))g_style)(self, s); }
static long interior_style(id self, SEL s) { return g_dark ? 1 : ((long (*)(id, SEL))g_interior_style)(self, s); }

int ds_statusitems_enabled(void) { return !ds_params_off(FIX_ID); }

void ds_statusitems_install(void) {
    /* light items need the dark bar: none where dm.menubar.v1 is not in place */
    if (g_installed || !ds_statusitems_enabled() || !ds_menubar_active()) return;
    g_installed = 1;
    Class cell = objc_getClass("NSStatusBarButtonCell");
    if (cell) {
        g_style = class_replaceMethod(cell, sel_registerName("backgroundStyle"), (IMP)style, "q@:");
        g_interior_style = class_replaceMethod(cell, sel_registerName("interiorBackgroundStyle"), (IMP)interior_style, "q@:");
        if (!g_style) g_style = class_getMethodImplementation(class_getSuperclass(cell), sel_registerName("backgroundStyle"));
        if (!g_interior_style) g_interior_style = class_getMethodImplementation(class_getSuperclass(cell), sel_registerName("interiorBackgroundStyle"));
    }
    g_status_process = app_is("com.apple.systemuiserver") || app_is("com.apple.notificationcenterui");
    if (g_status_process) {
        g_gc = objc_getClass("NSGraphicsContext"); g_view = objc_getClass("NSView"); g_sbw = objc_getClass("NSStatusBarWindow");
        g_drawimage = (void (*)(CGContextRef, CGRect, CGImageRef))dlsym(RTLD_DEFAULT, "CGContextDrawImage");
        if (g_drawimage) ds_rebind_symbol("CGContextDrawImage", (void *)drawimage);
        g_setstroke = (void (*)(CGContextRef, CGColorRef))dlsym(RTLD_DEFAULT, "CGContextSetStrokeColorWithColor");
        if (g_setstroke) ds_rebind_symbol("CGContextSetStrokeColorWithColor", (void *)setstroke);
    }
}

void ds_statusitems_apply(int dark) {
    if (!g_installed) dark = 0;
    if (dark == g_dark) return;
    g_dark = dark;
    /* the process's status-bar windows redraw */
    id *nsapp = (id *)dlsym(RTLD_DEFAULT, "NSApp");
    Class sbw = objc_getClass("NSStatusBarWindow");
    if (!nsapp || !*nsapp || !sbw) return;
    CFArrayRef windows = (CFArrayRef)SEND(id, *nsapp, "windows");
    for (CFIndex i = 0; windows && i < CFArrayGetCount(windows); i++) {
        id w = (id)CFArrayGetValueAtIndex(windows, i);
        if (!((BOOL (*)(id, SEL, Class))objc_msgSend)(w, sel_registerName("isKindOfClass:"), sbw)) continue;
        id frame = SEND(id, SEND(id, w, "contentView"), "superview");
        if (frame) ((void (*)(id, SEL, BOOL))objc_msgSend)(frame, sel_registerName("setNeedsDisplay:"), 1);
        SEND(void, w, "display");
    }
}
