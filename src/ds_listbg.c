#include "ds_listbg.h"
#include "ds_palette.h"
#include "ds_color.h"
#include "ds_paint.h"      /* ds_is_active */
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>   /* CGFloat */

static id dark_bg(void) { return ds_color(ds_col_field()); }   /* immortal: see ds_color.h */
/* Inactive, our colour stored in a view while dark (a browser column copies
   its browser's -backgroundColor when made: Chess's Open panel) reads as
   the native colour it stands for. */
static id native_of(id c) {
    return c && c == dark_bg()
        ? ((id (*)(id, SEL))objc_msgSend)((id)objc_getClass("NSColor"), sel_registerName("controlBackgroundColor"))
        : c;
}
/* Reference-free: swizzle -backgroundColor on the list container classes so that
   whenever a list repaints its background it queries our dark color (when active)
   or the original (when inactive). This reaches lists in a windowless XPC host and
   needs no view reference or pane-load timing. */
static IMP g_bg_orig[4];   /* 0=table 1=scroll 2=clip 3=browser */
static id  imp_bg_i(int i, id self, SEL _cmd) {
    if (ds_is_active()) return dark_bg();
    return native_of(g_bg_orig[i] ? ((id (*)(id, SEL))g_bg_orig[i])(self, _cmd) : (id)0);
}
static id imp_bg_table(id s, SEL c)  { return imp_bg_i(0, s, c); }
static id imp_bg_scroll(id s, SEL c) { return imp_bg_i(1, s, c); }
static id imp_bg_clip(id s, SEL c)   { return imp_bg_i(2, s, c); }
/* A browser's own background (its empty columns and the space past the last:
   AppKit's default is a literal +whiteColor, which no system colour reaches;
   Chess's Open panel, column view) is the list colour while active, as
   Mojave's columns are. Only a light one: a colour an app chose stays. */
static int is_light(id c) {
    if (!c) return 0;
    id rgb = ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("colorUsingColorSpaceName:"),
                                                 (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!rgb) return 0;
    double r = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("redComponent")),
           g = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("greenComponent")),
           b = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("blueComponent")),
           a = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("alphaComponent"));
    return a > 0 && (r + g + b) / 3 >= 0.5;
}
static id imp_bg_browser(id self, SEL _cmd) {
    id own = g_bg_orig[3] ? ((id (*)(id, SEL))g_bg_orig[3])(self, _cmd) : (id)0;
    return ds_is_active() ? (is_light(own) ? dark_bg() : own) : native_of(own);
}
static void swap_bg(const char *cls, IMP imp, int slot) {
    Class c = objc_getClass(cls);
    if (!c) return;
    Method m = class_getInstanceMethod(c, sel_registerName("backgroundColor"));
    if (!m) return;
    if (!g_bg_orig[slot]) g_bg_orig[slot] = method_getImplementation(m);
    method_setImplementation(m, imp);
}

void ds_listbg_install(void) {
    swap_bg("NSTableView",  (IMP)imp_bg_table,  0);
    swap_bg("NSScrollView", (IMP)imp_bg_scroll, 1);
    swap_bg("NSClipView",   (IMP)imp_bg_clip,   2);
    swap_bg("NSBrowser",    (IMP)imp_bg_browser, 3);
}
