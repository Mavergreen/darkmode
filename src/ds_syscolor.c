#include "ds_syscolor.h"
#include "ds_paint.h"
#include "ds_color.h"
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>
#include <stdlib.h>

/* Dark values for the System colours we theme (spec table). Anything else
   (window background, accent/highlight, scrollers, focus ring) resolves
   natively: CoreUI/ds_paint already draws that chrome, accents stay accents. */
static int table(const char *n, ds_rgba *o) {
    static const char *text[] = { "textColor", "controlTextColor", "headerTextColor", "selectedTextColor",
                                  "selectedControlTextColor", "windowFrameTextColor", (void *)0 };
    for (const char **p = text; *p; ++p) if (strcmp(n, *p) == 0) { *o = ds_col_text(); return 1; }
    if (strcmp(n, "textBackgroundColor") == 0)    { *o = ds_col_text_bg(); return 1; }
    if (strcmp(n, "controlBackgroundColor") == 0) { *o = ds_col_field(); return 1; }
    if (strcmp(n, "selectedTextBackgroundColor") == 0 || strcmp(n, "selectedControlColor") == 0) {
        *o = ds_col_selection(); return 1; }
    if (strcmp(n, "disabledControlTextColor") == 0) { ds_rgba c = { 1, 1, 1, 0.247f }; *o = c; return 1; }
    /* Mojave's: white at 25% (reference/catalogues/macos-10.14.6.dark), a
       control's face over what it sits on; natively a light grey, which drew
       Contacts' "All Contacts" label a light box after a switch */
    if (strcmp(n, "controlColor") == 0)          { ds_rgba c = { 1, 1, 1, 0.247f }; *o = c; return 1; }
    if (strcmp(n, "gridColor") == 0)              { *o = ds_col_grid(); return 1; }
    if (strcmp(n, "secondarySelectedControlColor") == 0) { *o = ds_col_control(); return 1; }
    /* the second stripe of striped tables; native Dark Mode's is 4.7% white
       over its 0.118 row, 0.159 opaque */
    if (strcmp(n, "controlAlternatingRowColor") == 0) { ds_rgba c = { 0.159f, 0.159f, 0.159f, 1 }; *o = c; return 1; }
    return 0;
}

int ds_syscolor_lookup(const char *name, ds_rgba *out) {
    ds_rgba tmp;
    return name && table(name, out ? out : &tmp);
}

/* A layer-backed text field draws through AppKit's private NSTextLayer
   (text as a mask over colour layers), called by Core Animation with no view
   focused: while one of its draw methods runs on this thread, that is a view
   drawing to the screen too (it_textlayer). */
static __thread int g_textlayer;
enum { T_DRAW, T_MASK, T_GC, T_MAX };
static IMP o_tl[T_MAX];
static void h_tl_draw(id self, SEL _cmd, void *ctx) {
    g_textlayer++; ((void (*)(id, SEL, void *))o_tl[T_DRAW])(self, _cmd, ctx); g_textlayer--; }
static void h_tl_mask(id self, SEL _cmd, id layer, void *ctx) {
    g_textlayer++; ((void (*)(id, SEL, id, void *))o_tl[T_MASK])(self, _cmd, layer, ctx); g_textlayer--; }
static void h_tl_gc(id self, SEL _cmd, id gc) {
    g_textlayer++; ((void (*)(id, SEL, id))o_tl[T_GC])(self, _cmd, gc); g_textlayer--; }

int ds_syscolor_in_textlayer(void) { return ds_is_active() && g_textlayer; }

int ds_syscolor_resolving(void) {
    if (!ds_is_active()) return 0;
    if (g_textlayer) return 1;
    Class gc = objc_getClass("NSGraphicsContext");
    if (!gc) return 0;
    if (!((id (*)(Class, SEL))objc_msgSend)(gc, sel_registerName("currentContext"))) return 0;
    /* A screen context stays current between events (saving runs there too);
       only a focused view means "a view is drawing right now". */
    Class nv = objc_getClass("NSView");
    if (!nv || !((id (*)(Class, SEL))objc_msgSend)(nv, sel_registerName("focusView"))) return 0;
    return ((signed char (*)(Class, SEL))objc_msgSend)(gc, sel_registerName("currentContextDrawingToScreen")) != 0;
}

/* The dark stand-in for a System colour, or nil when it should resolve
   natively. Name comes from -colorNameComponent (catalog "System"). */
static id dark_for(id self) {
    if (!ds_syscolor_resolving()) return (id)0;
    id name = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("colorNameComponent"));
    const char *n = name ? ((const char *(*)(id, SEL))objc_msgSend)(name, sel_registerName("UTF8String")) : 0;
    ds_rgba c;
    return (n && table(n, &c)) ? ds_color(c) : (id)0;
}

enum { S_SET, S_FILL, S_STROKE, S_CONVNAME, S_CONVSPACE, S_CGCOLOR, S_ALPHA, S_WITHALPHA, S_MAX };
static IMP o[S_MAX];

static void h_set(id self, SEL _cmd)    { id d = dark_for(self); if (d) ((void (*)(id, SEL))objc_msgSend)(d, _cmd); else ((void (*)(id, SEL))o[S_SET])(self, _cmd); }
static void h_fill(id self, SEL _cmd)   { id d = dark_for(self); if (d) ((void (*)(id, SEL))objc_msgSend)(d, _cmd); else ((void (*)(id, SEL))o[S_FILL])(self, _cmd); }
static void h_stroke(id self, SEL _cmd) { id d = dark_for(self); if (d) ((void (*)(id, SEL))objc_msgSend)(d, _cmd); else ((void (*)(id, SEL))o[S_STROKE])(self, _cmd); }
static id h_convname(id self, SEL _cmd, id space, id device) {
    id d = dark_for(self);
    return d ? ((id (*)(id, SEL, id, id))objc_msgSend)(d, _cmd, space, device)
             : ((id (*)(id, SEL, id, id))o[S_CONVNAME])(self, _cmd, space, device);
}
static id h_convspace(id self, SEL _cmd, id space) {
    id d = dark_for(self);
    return d ? ((id (*)(id, SEL, id))objc_msgSend)(d, _cmd, space)
             : ((id (*)(id, SEL, id))o[S_CONVSPACE])(self, _cmd, space);
}
static void *h_cgcolor(id self, SEL _cmd) {
    id d = dark_for(self);
    return d ? ((void *(*)(id, SEL))objc_msgSend)(d, _cmd) : ((void *(*)(id, SEL))o[S_CGCOLOR])(self, _cmd);
}
static double h_alpha(id self, SEL _cmd) {
    id d = dark_for(self);
    return d ? ((double (*)(id, SEL))objc_msgSend)(d, _cmd) : ((double (*)(id, SEL))o[S_ALPHA])(self, _cmd);
}
static id h_withalpha(id self, SEL _cmd, double a) {
    id d = dark_for(self);
    return d ? ((id (*)(id, SEL, double))objc_msgSend)(d, _cmd, a)
             : ((id (*)(id, SEL, double))o[S_WITHALPHA])(self, _cmd, a);
}

/* Hook `name` on NSDynamicSystemColor only. If the class defines it, swap its
   IMP; if it only inherits it (from NSCatalogColor), add an override to this
   class so NSCatalogColor and other subclasses are untouched. The type
   encoding must match what our hook assumes, else skip (safety). */
static void hook(Class k, const char *name, const char *enc, IMP imp, int slot) {
    SEL sel = sel_registerName(name);
    Method m = class_getInstanceMethod(k, sel);
    if (!m || strcmp(method_getTypeEncoding(m), enc) != 0) return;
    unsigned n = 0; int own = 0;
    Method *list = class_copyMethodList(k, &n);
    for (unsigned i = 0; i < n; i++) if (method_getName(list[i]) == sel) own = 1;
    free(list);
    o[slot] = method_getImplementation(m);
    if (own) method_setImplementation(m, imp);
    else class_addMethod(k, sel, imp, enc);
}

void ds_syscolor_install(void) {
    static int done = 0;
    if (done) return;
    Class k = objc_getClass("NSDynamicSystemColor");
    if (!k) return;
    done = 1;
    hook(k, "set",                              "v16@0:8",           (IMP)h_set,       S_SET);
    hook(k, "setFill",                          "v16@0:8",           (IMP)h_fill,      S_FILL);
    hook(k, "setStroke",                        "v16@0:8",           (IMP)h_stroke,    S_STROKE);
    hook(k, "colorUsingColorSpaceName:device:", "@32@0:8@16@24",     (IMP)h_convname,  S_CONVNAME);
    hook(k, "colorUsingColorSpace:",            "@24@0:8@16",        (IMP)h_convspace, S_CONVSPACE);
    hook(k, "CGColor",                          "^{CGColor=}16@0:8", (IMP)h_cgcolor,   S_CGCOLOR);
    hook(k, "alphaComponent",                   "d16@0:8",           (IMP)h_alpha,     S_ALPHA);
    hook(k, "colorWithAlphaComponent:",         "@24@0:8d16",        (IMP)h_withalpha, S_WITHALPHA);
    Class tl = objc_getClass("NSTextLayer");
    static const struct { const char *sel, *enc; IMP imp; } tls[T_MAX] = {
        { "drawInContext:",                 "v24@0:8^{CGContext=}16",               (IMP)h_tl_draw },
        { "drawLayer:inLinearMaskContext:", "v32@0:8@16^{CALinearMaskContext=}24", (IMP)h_tl_mask },
        { "drawInGraphicsContext:",         "v24@0:8@16",                           (IMP)h_tl_gc },
    };
    for (int i = 0; tl && i < T_MAX; i++) {
        Method m = class_getInstanceMethod(tl, sel_registerName(tls[i].sel));
        if (!m || strcmp(method_getTypeEncoding(m), tls[i].enc) != 0) continue;
        o_tl[i] = method_getImplementation(m);
        if (!class_addMethod(tl, method_getName(m), tls[i].imp, tls[i].enc)) method_setImplementation(m, tls[i].imp);
    }
}
