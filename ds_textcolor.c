#include "ds_textcolor.h"
#include "ds_palette.h"
#include "ds_paint.h"
#include "ds_color.h"
#include <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <objc/message.h>

/* Swapped system-colour methods must return immortal colours, like the catalog
   singletons they replace: AppKit over-releases system colours during nib
   decoding (TextEdit File > Duplicate crashed). See ds_color.h. */
static id ds_make_color(ds_rgba c) { return ds_color(c); }

/* saved original class-method IMPs by slot */
enum { K_TEXT, K_WINDOW, K_CONTROL, K_MAX };
static IMP g_orig[K_MAX];

static id call_orig(int slot, id self, SEL _cmd) {
    if (slot >= 0 && slot < K_MAX && g_orig[slot]) return ((id(*)(id, SEL))g_orig[slot])(self, _cmd);
    return (id)0;
}
static id imp_window(id self, SEL _cmd)  { return ds_is_active() ? ds_make_color(ds_col_window())  : call_orig(K_WINDOW, self, _cmd); }
static id imp_control(id self, SEL _cmd) { return ds_is_active() ? ds_make_color(ds_col_control()) : call_orig(K_CONTROL, self, _cmd); }

/* Save the original IMP (once) into slot, then install ours. Several foreground
   selectors share K_TEXT: when inactive they return the first-saved near-black text
   color, which is acceptable (all are near-black); give a selector its own slot if a
   specific one looks wrong when inactive. */
static void ds_swap(const char *name, IMP imp, int slot) {
    Class cls = objc_getClass("NSColor");
    if (!cls) return;
    SEL sel = sel_registerName(name);
    Method m = class_getClassMethod(cls, sel);
    if (!m) return;
    if (slot >= 0 && slot < K_MAX && !g_orig[slot]) g_orig[slot] = method_getImplementation(m);
    method_setImplementation(m, imp);
}

/* Windows created before our swizzle cached their backgroundColor from the
   pre-swizzle +windowBackgroundColor, and nothing re-queries it at draw time
   (so swizzling alone leaves the window/content background light). Re-apply our
   dark color to each existing window and force a redraw. Called from the SIMBL
   load constructor, which runs on the main thread — required for AppKit window
   enumeration. */
static char k_own_bg;
static IMP g_win_bg;   /* the original -[NSWindow backgroundColor]: below */
static int is_archived_window_grey(id c);
/* One window to the current mode: dark set on it explicitly (its own colour
   kept the first time, to give back), or in light its own colour back. A
   window's default background is 10.9's grey (232/255, as nibs archive it),
   and set explicitly a window with a bottom bar draws it flat: for that grey,
   or a window made dark holding ours, nil, which gives the default back
   (it_switch "bottom bar", to light). */
static int is_clear(id c) {
    return c && ((CGFloat (*)(id, SEL))objc_msgSend)(c, sel_registerName("alphaComponent")) < 0.01;
}
static void window_background_apply(id win) {
    SEL setBg = sel_registerName("setBackgroundColor:"), get = sel_registerName("backgroundColor");
    id own = objc_getAssociatedObject(win, &k_own_bg);
    if (ds_is_active()) {
        if (!own) {   /* not ours for an archived grey: the original getter */
            own = g_win_bg ? ((id (*)(id, SEL))g_win_bg)(win, get) : ((id (*)(id, SEL))objc_msgSend)(win, get);
            /* a clear window (a popover's) stays clear, as launched dark:
               it_switch "clear window" */
            if (is_clear(own)) return;
            if (own) objc_setAssociatedObject(win, &k_own_bg, own, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        ((void (*)(id, SEL, id))objc_msgSend)(win, setBg, ds_make_color(ds_col_window()));
    } else if (own) {
        ((void (*)(id, SEL, id))objc_msgSend)(win, setBg, is_archived_window_grey(own) ? (id)0 : own);
        objc_setAssociatedObject(win, &k_own_bg, 0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        /* made while dark, its background asked for then: ours, which
           would stay dark (it_switch "panel and child window") */
        id bg = g_win_bg ? ((id (*)(id, SEL))g_win_bg)(win, get) : ((id (*)(id, SEL))objc_msgSend)(win, get);
        if (ds_color_is_ours(bg)) ((void (*)(id, SEL, id))objc_msgSend)(win, setBg, (id)0);
    }
}
void ds_window_backgrounds_apply(void) {
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = ((id (*)(Class, SEL))objc_msgSend)(appc, sel_registerName("sharedApplication"));
    if (!app) return;
    id windows = ((id (*)(id, SEL))objc_msgSend)(app, sel_registerName("windows"));
    if (!windows) return;
    unsigned long count = ((unsigned long (*)(id, SEL))objc_msgSend)(windows, sel_registerName("count"));
    SEL objAt = sel_registerName("objectAtIndex:");
    for (unsigned long i = 0; i < count; i++) {
        id win = ((id (*)(id, SEL, unsigned long))objc_msgSend)(windows, objAt, i);
        if (win) window_background_apply(win);
    }
}

/* Nibs often archive 10.9's window grey (232/255) as a literal colour
   instead of windowBackgroundColor (Keychain Access's item windows). While
   active, -[NSWindow backgroundColor] answers ours for exactly that grey; a
   grey or colour of the app's own choosing is left alone. */
static int is_archived_window_grey(id c) {
    id rgb = ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("colorUsingColorSpaceName:"),
                                                 (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!rgb) return 0;
    CGFloat k[4];
    const char *n[4] = { "redComponent", "greenComponent", "blueComponent", "alphaComponent" };
    for (int i = 0; i < 4; i++) k[i] = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName(n[i]));
    const CGFloat g = 232.0 / 255, e = 0.5 / 255;
    return k[3] > 0.99 && k[0] > g - e && k[0] < g + e && k[1] > g - e && k[1] < g + e
        && k[2] > g - e && k[2] < g + e;
}
static id imp_win_bg(id self, SEL _cmd) {
    id c = ((id (*)(id, SEL))g_win_bg)(self, _cmd);
    return c && ds_is_active() && is_archived_window_grey(c) ? ds_make_color(ds_col_window()) : c;
}

/* A window with a content border (a bottom bar: Font Book's, Contacts') whose
   background is not set on it draws its content area in 10.9's grey whatever
   -backgroundColor answers; one set explicitly draws that colour. While
   active, a window given a content border gets ours set on it, as a switch
   does (it_switch "bottom bar", made dark). */
static IMP g_set_border;
static void imp_set_border(id self, SEL _cmd, CGFloat t, unsigned long edge) {
    ((void (*)(id, SEL, CGFloat, unsigned long))g_set_border)(self, _cmd, t, edge);
    if (ds_is_active() && t > 0) window_background_apply(self);
}

void ds_textcolor_install(void) {
    if (!objc_getClass("NSColor")) return;
    /* Text colours and controlBackgroundColor are no longer swapped: AppKit's
       own dynamic colours resolve dark while drawing (ds_syscolor), which also
       covers instances fetched before activation and restores on light. */
    ds_swap("windowBackgroundColor",    (IMP)imp_window,  K_WINDOW);
    ds_swap("controlColor",             (IMP)imp_control, K_CONTROL);
    Class w = objc_getClass("NSWindow");
    Method m = w ? class_getInstanceMethod(w, sel_registerName("backgroundColor")) : 0;
    if (m && !g_win_bg) { g_win_bg = method_getImplementation(m); method_setImplementation(m, (IMP)imp_win_bg); }
    Method mb = w ? class_getInstanceMethod(w, sel_registerName("setContentBorderThickness:forEdge:")) : 0;
    if (mb && !g_set_border) { g_set_border = method_getImplementation(mb); method_setImplementation(mb, (IMP)imp_set_border); }
}
