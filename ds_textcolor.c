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
void ds_window_backgrounds_apply(void) {
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = ((id (*)(Class, SEL))objc_msgSend)(appc, sel_registerName("sharedApplication"));
    if (!app) return;
    id windows = ((id (*)(id, SEL))objc_msgSend)(app, sel_registerName("windows"));
    if (!windows) return;
    unsigned long count = ((unsigned long (*)(id, SEL))objc_msgSend)(windows, sel_registerName("count"));
    id dark = ds_is_active() ? ds_make_color(ds_col_window()) : 0;
    SEL objAt = sel_registerName("objectAtIndex:");
    SEL setBg = sel_registerName("setBackgroundColor:");
    for (unsigned long i = 0; i < count; i++) {
        id win = ((id (*)(id, SEL, unsigned long))objc_msgSend)(windows, objAt, i);
        if (!win) continue;
        /* the window's own colour (a textured window's pattern, an app's
           choice) is kept the first time ours replaces it, and given back */
        id own = objc_getAssociatedObject(win, &k_own_bg);
        if (dark) {
            if (!own) {
                SEL get = sel_registerName("backgroundColor");   /* not ours for an archived grey: the original */
                own = g_win_bg ? ((id (*)(id, SEL))g_win_bg)(win, get) : ((id (*)(id, SEL))objc_msgSend)(win, get);
                if (own) objc_setAssociatedObject(win, &k_own_bg, own, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            ((void (*)(id, SEL, id))objc_msgSend)(win, setBg, dark);
        } else if (own) {
            ((void (*)(id, SEL, id))objc_msgSend)(win, setBg, own);
            objc_setAssociatedObject(win, &k_own_bg, 0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            /* made while dark, its background asked for then: ours, which
               would stay dark (it_switch "panel and child window") */
            SEL get = sel_registerName("backgroundColor");
            id bg = g_win_bg ? ((id (*)(id, SEL))g_win_bg)(win, get) : ((id (*)(id, SEL))objc_msgSend)(win, get);
            if (ds_color_is_ours(bg))
                ((void (*)(id, SEL, id))objc_msgSend)(win, setBg,
                    ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSColor"), sel_registerName("windowBackgroundColor")));
        }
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
}
