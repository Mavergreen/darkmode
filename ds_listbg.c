#include "ds_listbg.h"
#include "ds_palette.h"
#include "ds_color.h"
#include "ds_paint.h"      /* ds_is_active */
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>

static id dark_bg(void) { return ds_color(ds_col_field()); }   /* immortal: see ds_color.h */
/* Reference-free: swizzle -backgroundColor on the list container classes so that
   whenever a list repaints its background it queries our dark color (when active)
   or the original (when inactive). This reaches lists in a windowless XPC host and
   needs no view reference or pane-load timing. */
static IMP g_bg_orig[3];   /* 0=table 1=scroll 2=clip */
static id  imp_bg_i(int i, id self, SEL _cmd) {
    if (ds_is_active()) return dark_bg();
    return g_bg_orig[i] ? ((id (*)(id, SEL))g_bg_orig[i])(self, _cmd) : (id)0;
}
static id imp_bg_table(id s, SEL c)  { return imp_bg_i(0, s, c); }
static id imp_bg_scroll(id s, SEL c) { return imp_bg_i(1, s, c); }
static id imp_bg_clip(id s, SEL c)   { return imp_bg_i(2, s, c); }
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
}
