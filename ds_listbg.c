#include "ds_listbg.h"
#include "ds_palette.h"
#include "ds_color.h"
#include "ds_paint.h"      /* ds_is_active */
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>

static id native_bg(void) {
    return ((id (*)(Class, SEL))objc_msgSend)(
        objc_getClass("NSColor"), sel_registerName("windowBackgroundColor"));
}
static id dark_bg(void) { return ds_color(ds_col_field()); }   /* immortal: see ds_color.h */
static int responds(id o, SEL s) {
    return ((char (*)(id, SEL, SEL))objc_msgSend)(o, sel_registerName("respondsToSelector:"), s);
}

/* Recurse a view tree; set list/scroll/box background to `color`. */
static void walk(id v, id color) {
    if (!v) return;
    const char *cn = object_getClassName(v);
    if (strstr(cn, "TableView") || strstr(cn, "OutlineView") ||
        strstr(cn, "ScrollView") || strstr(cn, "ClipView") || strstr(cn, "NSBox")) {
        SEL sb = sel_registerName("setBackgroundColor:");
        if (responds(v, sb)) ((void (*)(id, SEL, id))objc_msgSend)(v, sb, color);
    }
    id subs = ((id (*)(id, SEL))objc_msgSend)(v, sel_registerName("subviews"));
    if (!subs) return;
    unsigned long n = ((unsigned long (*)(id, SEL))objc_msgSend)(subs, sel_registerName("count"));
    SEL at = sel_registerName("objectAtIndex:");
    for (unsigned long i = 0; i < n; i++)
        walk(((id (*)(id, SEL, unsigned long))objc_msgSend)(subs, at, i), color);
}

/* Apply the current mode to every window's content view and force a repaint.
   The reference-free -backgroundColor getter swizzle (below) is what actually
   colors the lists — including in a windowless XPC host, where this walk is a
   no-op but the getter still applies on the next draw. We keep no cross-call
   view reference (that was a use-after-free hazard from the async toggle path). */
void ds_listbg_apply(void) {
    id color = ds_is_active() ? dark_bg() : native_bg();
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = ((id (*)(Class, SEL))objc_msgSend)(appc, sel_registerName("sharedApplication"));
    id wins = app ? ((id (*)(id, SEL))objc_msgSend)(app, sel_registerName("windows")) : (id)0;
    if (!wins) return;
    unsigned long n = ((unsigned long (*)(id, SEL))objc_msgSend)(wins, sel_registerName("count"));
    SEL at = sel_registerName("objectAtIndex:"), cvSel = sel_registerName("contentView"),
        snd = sel_registerName("setNeedsDisplay:"), disp = sel_registerName("display");
    for (unsigned long i = 0; i < n; i++) {
        id w = ((id (*)(id, SEL, unsigned long))objc_msgSend)(wins, at, i);
        id cv = w ? ((id (*)(id, SEL))objc_msgSend)(w, cvSel) : (id)0;
        if (!cv) continue;
        walk(cv, color);
        ((void (*)(id, SEL, char))objc_msgSend)(cv, snd, (char)1);
        if (ds_window_drawable(w))
            ((void (*)(id, SEL))objc_msgSend)(cv, disp);
    }
}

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
