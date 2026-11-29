#include "ds_iconview.h"
#include "ds_palette.h"
#include "ds_color.h"
#include "ds_paint.h"      /* ds_is_active */
#include <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <objc/message.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)

static id bg_key(void)    { return (id)CFSTR("IKImageBrowserBackgroundColorKey"); }
static id fg_attr(void)   { return (id)CFSTR("NSColor"); }   /* NSForegroundColorAttributeName */
static char g_requested;  /* associated-object key: the background the app asked for */

/* Calibrated-RGB components of an NSColor; 0 if it has none (a pattern image). */
static int rgb(id color, CGFloat *r, CGFloat *g, CGFloat *b) {
    if (!color) return 0;
    id c = MSG(id, id, SEL, id)(color, sel_registerName("colorUsingColorSpaceName:"),
                                (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!c) return 0;
    *r = MSG(CGFloat, id, SEL)(c, sel_registerName("redComponent"));
    *g = MSG(CGFloat, id, SEL)(c, sel_registerName("greenComponent"));
    *b = MSG(CGFloat, id, SEL)(c, sel_registerName("blueComponent"));
    return 1;
}
/* Finder's default icon-view background. A folder's own colour or picture
   (View Options) is anything else, and we leave it alone. */
static int is_white(id color) {
    CGFloat r, g, b;
    return rgb(color, &r, &g, &b) && r > 0.9 && g > 0.9 && b > 0.9;
}
static int is_dark(id color) {
    CGFloat r, g, b;
    return rgb(color, &r, &g, &b) && (r + g + b) / 3 < 0.5;
}

/* Hook `sel` on `cls` itself, even when `cls` only inherits it: adding the
   method leaves the superclass (NSObject's -setValue:forKey:) untouched. */
static IMP hook(Class cls, const char *name, IMP imp) {
    SEL sel = sel_registerName(name);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return 0;
    IMP orig = method_getImplementation(m);
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m)))
        method_setImplementation(m, imp);
    return orig;
}

/* -[IKImageBrowserView setValue:forKey:]: remember what the app asked for,
   and while dark swap a white background for ours. */
static IMP g_set_value;
static int g_in_set_value;   /* main thread only, as AppKit views are */
static void imp_set_value(id self, SEL _cmd, id value, id key) {
    if (key && MSG(char, id, SEL, id)(key, sel_registerName("isEqualToString:"), bg_key())) {
        objc_setAssociatedObject(self, &g_requested, value, OBJC_ASSOCIATION_RETAIN);
        if (ds_is_active() && is_white(value)) value = ds_color(ds_col_text_bg());
        g_in_set_value++;
        ((void (*)(id, SEL, id, id))g_set_value)(self, _cmd, value, key);
        g_in_set_value--;
        return;
    }
    ((void (*)(id, SEL, id, id))g_set_value)(self, _cmd, value, key);
}

/* -[IKImageBrowserView _setBackgroundColorWithRed:green:blue:alpha:]: the
   private setter Finder uses for a folder's View Options background. The
   attribute key above ends up here too; remember only direct calls. */
static IMP g_set_rgba;
static void imp_set_rgba(id self, SEL _cmd, float r, float g, float b, float a) {
    if (!g_in_set_value) {
        id c = MSG(id, Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat)(objc_getClass("NSColor"),
            sel_registerName("colorWithCalibratedRed:green:blue:alpha:"), r, g, b, a);
        objc_setAssociatedObject(self, &g_requested, c, OBJC_ASSOCIATION_RETAIN);
    }
    if (ds_is_active() && r > 0.9f && g > 0.9f && b > 0.9f) {
        ds_rgba d = ds_col_text_bg();
        r = (float)d.r; g = (float)d.g; b = (float)d.b;
    }
    ((void (*)(id, SEL, float, float, float, float))g_set_rgba)(self, _cmd, r, g, b, a);
}

/* -[IKIconCell titleAttributesForSettings:clip:]: icon titles are black on
   ImageKit's white; while dark, make a dark title colour light. Light ones
   (a selected title on its blue pill, desktop labels) are already readable. */
static IMP g_title_attrs;
static id imp_title_attrs(id self, SEL _cmd, void *settings, char clip) {
    id d = ((id (*)(id, SEL, void *, char))g_title_attrs)(self, _cmd, settings, clip);
    if (!d || !ds_is_active()) return d;
    id fg = MSG(id, id, SEL, id)(d, sel_registerName("objectForKey:"), fg_attr());
    if (!is_dark(fg)) return d;
    id m = MSG(id, id, SEL)(d, sel_registerName("mutableCopy"));
    MSG(void, id, SEL, id, id)(m, sel_registerName("setObject:forKey:"), ds_color(ds_col_text()), fg_attr());
    return MSG(id, id, SEL)(m, sel_registerName("autorelease"));
}

void ds_iconview_install(void) {
    Class view = objc_getClass("IKImageBrowserView"), cell = objc_getClass("IKIconCell");
    if (view && !g_set_value) g_set_value = hook(view, "setValue:forKey:", (IMP)imp_set_value);
    if (view && !g_set_rgba)
        g_set_rgba = hook(view, "_setBackgroundColorWithRed:green:blue:alpha:", (IMP)imp_set_rgba);
    if (cell && !g_title_attrs) g_title_attrs = hook(cell, "titleAttributesForSettings:clip:", (IMP)imp_title_attrs);
}

/* Re-set each browser view's background through the hook (dark, or the
   app's own again) and drop its cells, whose title images are cached. */
static void walk(id v, Class k) {
    if (!v) return;
    if (MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), k)) {
        id want = objc_getAssociatedObject(v, &g_requested);
        if (!want) want = MSG(id, id, SEL, id)(v, sel_registerName("valueForKey:"), bg_key());
        MSG(void, id, SEL, id, id)(v, sel_registerName("setValue:forKey:"), want, bg_key());
        MSG(void, id, SEL)(v, sel_registerName("reloadData"));
        MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++)
        walk(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), i), k);
}

void ds_iconview_apply(void) {
    ds_iconview_install();                    /* ImageKit may have loaded since */
    Class k = objc_getClass("IKImageBrowserView"), appc = objc_getClass("NSApplication");
    if (!k || !appc) return;
    id app = MSG(id, Class, SEL)(appc, sel_registerName("sharedApplication"));
    id wins = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long n = wins ? MSG(unsigned long, id, SEL)(wins, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) {
        id w = MSG(id, id, SEL, unsigned long)(wins, sel_registerName("objectAtIndex:"), i);
        id cv = w ? MSG(id, id, SEL)(w, sel_registerName("contentView")) : (id)0;
        walk(cv, k);
    }
}
