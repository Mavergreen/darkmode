#include "ds_menubar.h"
#include "ds_statusitems.h"
#include "ds_rebind.h"
#include "ds_params.h"
#include "ds_palette.h"
#include <dlfcn.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>
#include <libkern/OSAtomic.h>

/* Provisional (plan Task 3 Step 1): the spike's values; to be measured
   against the host's own dark bar. */
const double ds_menubar_white[2] = { 0, 0 };            /* no white veil */
const double ds_menubar_bar[4] = { 1, 0, 0.1, 0.85 };   /* bottom line kept, no grey, tint 0.1 at 85% */
const double ds_menubar_black[2] = { 1, 1 };            /* the Apple logo, light */

#define FIX_ID "dm.menubar.v2"

static CFStringRef filter_key(void) {
    CFStringRef *k = (CFStringRef *)dlsym(RTLD_DEFAULT, "kCGMenuBarFilterKey");
    return k && *k ? *k : CFSTR("menuBarFilter");   /* its value on 10.9 */
}

static CFArrayRef vec(const double *v, CFIndex n) {
    CFMutableArrayRef a = CFArrayCreateMutable(NULL, n, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; i < n; i++) {
        CFNumberRef num = CFNumberCreate(NULL, kCFNumberDoubleType, &v[i]);
        CFArrayAppendValue(a, num);
        CFRelease(num);
    }
    return a;
}

CFDictionaryRef ds_menubar_global(CFDictionaryRef global, int dark) {
    if (!dark || !global || CFGetTypeID(global) != CFDictionaryGetTypeID()) return NULL;
    CFStringRef key = filter_key();
    CFTypeRef f = CFDictionaryGetValue(global, key);
    if (!f || f == kCFBooleanFalse) return NULL;   /* translucency off: the app's own drawing is the bar */
    CFArrayRef w = vec(ds_menubar_white, 2), b = vec(ds_menubar_bar, 4), k = vec(ds_menubar_black, 2);
    const void *fk[] = { CFSTR("inputBarWhiteParams"), CFSTR("inputBarColor"), CFSTR("inputAppleBlackParams") };
    const void *fv[] = { w, b, k };
    CFDictionaryRef filter = CFDictionaryCreate(NULL, fk, fv, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(w); CFRelease(b); CFRelease(k);
    CFMutableDictionaryRef g = CFDictionaryCreateMutableCopy(NULL, 0, global);
    CFDictionarySetValue(g, key, filter);
    CFRelease(filter);
    return g;
}

int ds_menubar_title_fill(CGColorSpaceModel model, const CGFloat *c, size_t n, CGFloat out[4]) {
    CGFloat v, a;
    if (model == kCGColorSpaceModelMonochrome && n == 2) { v = c[0]; a = c[1]; }
    else if (model == kCGColorSpaceModelRGB && n == 4) {
        CGFloat lo = c[0], hi = c[0];
        for (int i = 1; i < 3; i++) { if (c[i] < lo) lo = c[i]; if (c[i] > hi) hi = c[i]; }
        if (hi - lo > 0.05) return 0;   /* a colour, not a grey */
        v = (c[0] + c[1] + c[2]) / 3; a = c[3];
    } else return 0;
    if (v >= 0.5) return 0;
    CGFloat light = 1 - v * 0.5;   /* black to white; a grey (a disabled title) to a lighter grey */
    out[0] = out[1] = out[2] = light; out[3] = a;
    return 1;
}

/* ---- the hooks */
static int g_installed, g_dark;
static ds_menubar_cuidraw_fn g_real_cuidraw;
static int (*g_setbars)(int, CFArrayRef, CFDictionaryRef);
static void (*g_setfill)(CGContextRef, CGColorRef);

/* the contexts that drew a menu-bar widget, and the image that drew them; a
   context that then draws any other widget is forgotten (its address may be a
   freed bar context's, reused by a menu). Fills come from any thread. */
#define NCTX 8
static struct { CGContextRef ctx; const void *image; } g_ctx[NCTX];
static OSSpinLock g_ctx_lock = OS_SPINLOCK_INIT;

static const void *image_of(const void *addr) {
    Dl_info i;
    return addr && dladdr(addr, &i) ? i.dli_fbase : NULL;
}
static void note_ctx(CGContextRef c, const void *image) {
    OSSpinLockLock(&g_ctx_lock);
    int i;
    for (i = 0; i < NCTX && g_ctx[i].ctx != c; i++) {}
    if (i == NCTX) i = NCTX - 1;   /* new: push out the oldest */
    memmove(g_ctx + 1, g_ctx, i * sizeof *g_ctx);
    g_ctx[0].ctx = c; g_ctx[0].image = image;
    OSSpinLockUnlock(&g_ctx_lock);
}
static void forget_ctx(CGContextRef c) {
    OSSpinLockLock(&g_ctx_lock);
    for (int i = 0; i < NCTX; i++) if (g_ctx[i].ctx == c) g_ctx[i].ctx = NULL, g_ctx[i].image = NULL;
    OSSpinLockUnlock(&g_ctx_lock);
}
static const void *bar_image(CGContextRef c) {
    const void *img = NULL;
    if (!c) return NULL;
    OSSpinLockLock(&g_ctx_lock);
    for (int i = 0; i < NCTX; i++) if (g_ctx[i].ctx == c) { img = g_ctx[i].image; break; }
    OSSpinLockUnlock(&g_ctx_lock);
    return img;
}

int ds_menubar_cuidraw(ds_menubar_cuidraw_fn real, const void *caller, void *renderer, CGRect frame,
                       CGContextRef ctx, CFDictionaryRef options, CFDictionaryRef *result) {
    int st = real ? real(renderer, frame, ctx, options, result) : 0;
    if (!g_installed) return st;   /* switched off: nothing noted */
    CFTypeRef w = options && CFGetTypeID(options) == CFDictionaryGetTypeID() ? CFDictionaryGetValue(options, CFSTR("widget")) : NULL;
    if (!ctx || !w || CFGetTypeID(w) != CFStringGetTypeID()) return st;
    int bar = CFEqual(w, CFSTR("kCUIWidgetMenuBar")), title = CFEqual(w, CFSTR("kCUIWidgetMenuTitle"));
    if (!bar && !title) { forget_ctx(ctx); return st; }
    note_ctx(ctx, image_of(caller));
    if (bar && g_dark) {   /* shows only with translucency off; Window Server's filter covers it otherwise */
        ds_rgba d = ds_col_window();
        CGContextSaveGState(ctx);
        CGContextSetRGBFillColor(ctx, d.r, d.g, d.b, 1);
        CGContextFillRect(ctx, frame);
        CGContextRestoreGState(ctx);
    }
    return st;
}

static int own_cuidraw(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    return ds_menubar_cuidraw(g_real_cuidraw, __builtin_return_address(0), r, f, c, o, res);
}

static int setbars(int cid, CFArrayRef bars, CFDictionaryRef global) {
    CFDictionaryRef g = ds_menubar_global(global, g_dark);
    int r = g_setbars(cid, bars, g ? g : global);
    if (g) CFRelease(g);
    return r;
}

static void setfill(CGContextRef c, CGColorRef col) {
    if (ds_statusitems_fill(c, col)) return;   /* a status item's fill (dm.statusitems.v1) */
    const void *img = g_dark && col ? bar_image(c) : NULL;
    if (img && image_of(__builtin_return_address(0)) == img) {
        CGFloat out[4];
        size_t n = CGColorGetNumberOfComponents(col);
        const CGFloat *k = CGColorGetComponents(col);
        if (k && ds_menubar_title_fill(CGColorSpaceGetModel(CGColorGetColorSpace(col)), k, n, out)) {
            CGContextSetRGBFillColor(c, out[0], out[1], out[2], out[3]);
            return;
        }
    }
    g_setfill(c, col);
}

/* With no Quartz Extreme (no OpenGL on the main display: VMware's and
   VirtualBox's 10.9) Window Server draws no translucent bar, whatever the
   setting, and ignores the shader we send: the bar would stay light. Then
   this process asks for no translucency, as the user can, so that the bar
   is its own drawing, which we fill dark (own_cuidraw, setfill). Only in its
   argument domain (in memory, this process alone; nothing is written), and
   at load, before HIToolbox reads the setting (MIP loads us inside
   -[NSApplication init], before the app's menu bar exists). */
static void opaque_without_qe(void) {
    int (*gl)(uint32_t) = (int (*)(uint32_t))dlsym(RTLD_DEFAULT, "CGDisplayUsesOpenGLAcceleration");
    if (!gl || gl(CGMainDisplayID())) return;
    id (*msg)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id defaults = msg((id)objc_getClass("NSUserDefaults"), sel_registerName("standardUserDefaults"));
    CFStringRef argdomain = CFSTR("NSArgumentDomain");
    if (!defaults) return;
    id have = ((id (*)(id, SEL, id))objc_msgSend)(defaults, sel_registerName("volatileDomainForName:"), (id)argdomain);
    CFMutableDictionaryRef d = have ? CFDictionaryCreateMutableCopy(NULL, 0, (CFDictionaryRef)have)
                                    : CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!d) return;
    CFDictionarySetValue(d, CFSTR("AppleEnableMenuBarTransparency"), kCFBooleanFalse);
    ((void (*)(id, SEL, id, id))objc_msgSend)(defaults, sel_registerName("setVolatileDomain:forName:"), (id)d, (id)argdomain);
    CFRelease(d);
}

void ds_menubar_install(int own) {
    if (g_installed || ds_params_off(FIX_ID)) return;
    g_setbars = (int (*)(int, CFArrayRef, CFDictionaryRef))dlsym(RTLD_DEFAULT, "CGSSetMenuBars");
    g_setfill = (void (*)(CGContextRef, CGColorRef))dlsym(RTLD_DEFAULT, "CGContextSetFillColorWithColor");
    if (!g_setbars || !g_setfill) return;   /* not 10.9's CoreGraphics: leave the bar alone */
    g_installed = 1;
    opaque_without_qe();
    ds_rebind_symbol("CGSSetMenuBars", (void *)setbars);
    ds_rebind_symbol("CGContextSetFillColorWithColor", (void *)setfill);
    if (own) {
        g_real_cuidraw = (ds_menubar_cuidraw_fn)dlsym(RTLD_DEFAULT, "CUIDraw");
        if (g_real_cuidraw) ds_rebind_symbol("CUIDraw", (void *)own_cuidraw);
    }
}

int ds_menubar_active(void) { return g_installed; }

void ds_menubar_apply(int dark) {
    if (!g_installed) dark = 0;
    if (dark == g_dark) return;
    g_dark = dark;
    /* HIToolbox: send the bar's settings again (MenuBarInstance::SetServerBounds,
       which calls CGSSetMenuBars), then redraw its titles */
    void (*invalidate)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "InvalidateMenuBarFilter");
    void (*draw)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "DrawMenuBar");
    if (invalidate) invalidate();
    if (draw) draw();
}
