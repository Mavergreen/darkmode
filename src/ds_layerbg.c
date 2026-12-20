#include "ds_layerbg.h"
#include "ds_remap.h"
#include "ds_paint.h"      /* ds_is_active */
#include "ds_params.h"     /* this app's rows */
#include "ds_role.h"       /* ds_role_color */
#include <ApplicationServices/ApplicationServices.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
#define SETBG_ENC "v24@0:8^{CGColor=}16"

/* View-class prefixes whose layer backgrounds are the app's fixed colours,
   each with a class whose presence says the app's code is loaded: fix
   dm.layerbg.prefix.v2, rows {prefix, sentinel, role} from this app's record
   (proof/apps/<bundle-id>.json, via ds_params). */
#define PREFIX_FIX "dm.layerbg.prefix.v2"
static struct { const char *prefix, *sentinel, *role; } g_rows[DS_FIX_ROWS];
static unsigned NROWS;
static int g_live[DS_FIX_ROWS];   /* the row's sentinel was present at install */
static void load_rows(void) {
    static int loaded;
    if (loaded) return;
    loaded = 1;
    ds_params_load();
    for (unsigned i = 0; i < ds_params_rows(PREFIX_FIX); i++) {
        const char *p = ds_params_get(PREFIX_FIX, i, "prefix"), *sen = ds_params_get(PREFIX_FIX, i, "sentinel");
        if (!p || !*p || !sen || !*sen) continue;   /* records check requires both */
        g_rows[NROWS].prefix = p;
        g_rows[NROWS].sentinel = ds_params_get(PREFIX_FIX, i, "sentinel");
        g_rows[NROWS].role = ds_params_get(PREFIX_FIX, i, "role");
        NROWS++;
    }
}

static IMP g_setbg;
static char k_orig;   /* the app's own colour, kept on the layer */

/* 1 + the row whose prefix names v's class or a superclass, else 0 */
static int listed_view(id v) {
    if (!v) return 0;
    Class nsview = objc_getClass("NSView");
    if (!nsview || !MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), nsview)) return 0;
    for (Class k = object_getClass(v); k && k != nsview; k = class_getSuperclass(k))
        for (unsigned i = 0; i < NROWS; i++)
            if (g_live[i] && strncmp(class_getName(k), g_rows[i].prefix, strlen(g_rows[i].prefix)) == 0) return (int)i + 1;
    return 0;
}

/* a listed view's layer, or a sublayer of one that has no view of its own
   (Mail's sort bar divider) */
static int listed_layer(id layer) {
    id d = MSG(id, id, SEL)(layer, sel_registerName("delegate"));
    if (d) return listed_view(d);
    id up = MSG(id, id, SEL)(layer, sel_registerName("superlayer"));
    return up && listed_view(MSG(id, id, SEL)(up, sel_registerName("delegate")));
}

int ds_layerbg_inside(id view) {
    for (id v = view; v; v = MSG(id, id, SEL)(v, sel_registerName("superview")))
        if (listed_view(v)) return 1;
    return 0;
}

/* A light colour's dark counterpart (a new reference), or NULL to keep it. */
static CGColorRef darkened(CGColorRef c, const char *role) {
    if (!c) return NULL;
    CGColorSpaceRef sp = CGColorGetColorSpace(c);
    const CGFloat *k = CGColorGetComponents(c);
    ds_rgba in;
    switch (CGColorSpaceGetModel(sp)) {
        case kCGColorSpaceModelMonochrome: in = (ds_rgba){ k[0], k[0], k[0], k[1] }; break;
        case kCGColorSpaceModelRGB:        in = (ds_rgba){ k[0], k[1], k[2], k[3] }; break;
        /* a pattern (Notes' paper): a texture over a light ground, taken as
           white, so the layer goes the role's flat dark, as Mojave's notes are */
        case kCGColorSpaceModelPattern: in = (ds_rgba){ 1, 1, 1, CGColorGetAlpha(c) }; break;
        default: return NULL;   /* the rest: as they are */
    }
    if ((in.r + in.g + in.b) / 3 < 0.5) return NULL;
    /* the remap's values are display values, as the palette's: device RGB
       (Generic RGB showed 0.27 where the same fill in device RGB shows 0.21) */
    ds_rgba o;
    if (!role || !ds_role_color(role, in, &o)) o = ds_adaptive_remap(in);
    CGFloat comps[4] = { o.r, o.g, o.b, o.a };
    CGColorSpaceRef dev = CGColorSpaceCreateDeviceRGB();
    CGColorRef out = dev ? CGColorCreate(dev, comps) : NULL;
    if (dev) CGColorSpaceRelease(dev);
    return out;
}

static void imp_setbg(id layer, SEL _cmd, CGColorRef c) {
    int row = listed_layer(layer);
    if (!row) {
        ((void (*)(id, SEL, CGColorRef))g_setbg)(layer, _cmd, c);
        return;
    }
    objc_setAssociatedObject(layer, &k_orig, (id)c, OBJC_ASSOCIATION_RETAIN);
    CGColorRef d = ds_is_active() ? darkened(c, g_rows[row - 1].role) : NULL;
    ((void (*)(id, SEL, CGColorRef))g_setbg)(layer, _cmd, d ? d : c);
    if (d) CGColorRelease(d);
}

void ds_layerbg_install(void) {
    load_rows();
    /* a row goes live once its sentinel's class exists: a framework may load
       after the hook is in, and apply (which calls this) looks again */
    int any = 0;
    for (unsigned i = 0; i < NROWS; i++) any |= g_live[i] = g_live[i] || objc_getClass(g_rows[i].sentinel) != 0;
    if (g_setbg || !any) return;   /* hooked already, or not one of these apps (yet: apply retries) */
    Class layer = objc_getClass("CALayer");
    Method m = layer ? class_getInstanceMethod(layer, sel_registerName("setBackgroundColor:")) : 0;
    if (!m || strcmp(method_getTypeEncoding(m), SETBG_ENC) != 0) return;
    g_setbg = method_setImplementation(m, (IMP)imp_setbg);
}

/* paint the layer its own colour again, through the hook */
static void repaint(id layer) {
    CGColorRef orig = (CGColorRef)objc_getAssociatedObject(layer, &k_orig);
    if (!orig) orig = MSG(CGColorRef, id, SEL)(layer, sel_registerName("backgroundColor"));   /* painted before the hook */
    if (orig) {
        CGColorRetain(orig);
        MSG(void, id, SEL, CGColorRef)(layer, sel_registerName("setBackgroundColor:"), orig);
        CGColorRelease(orig);
    }
}

static void walk(id v) {
    if (!v) return;
    id layer = MSG(id, id, SEL)(v, sel_registerName("layer"));
    if (layer && listed_view(v)) {
        repaint(layer);
        id subl = MSG(id, id, SEL)(layer, sel_registerName("sublayers"));
        unsigned long nl = subl ? MSG(unsigned long, id, SEL)(subl, sel_registerName("count")) : 0;
        for (unsigned long j = 0; j < nl; j++) {
            id sl = MSG(id, id, SEL, unsigned long)(subl, sel_registerName("objectAtIndex:"), j);
            if (!MSG(id, id, SEL)(sl, sel_registerName("delegate"))) repaint(sl);
        }
    }
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long j = 0; j < n; j++)
        walk(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), j));
}

void ds_layerbg_apply(void) {
    ds_layerbg_install();
    if (!g_setbg) return;
    Class appc = objc_getClass("NSApplication"), cat = objc_getClass("CATransaction");
    id app = appc ? MSG(id, Class, SEL)(appc, sel_registerName("sharedApplication")) : (id)0;
    id wins = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long n = wins ? MSG(unsigned long, id, SEL)(wins, sel_registerName("count")) : 0;
    if (cat) {   /* a switch, not an animation */
        MSG(void, Class, SEL)(cat, sel_registerName("begin"));
        MSG(void, Class, SEL, char)(cat, sel_registerName("setDisableActions:"), 1);
    }
    for (unsigned long i = 0; i < n; i++) {
        id w = MSG(id, id, SEL, unsigned long)(wins, sel_registerName("objectAtIndex:"), i);
        id cv = w ? MSG(id, id, SEL)(w, sel_registerName("contentView")) : (id)0;
        walk(cv ? MSG(id, id, SEL)(cv, sel_registerName("superview")) : (id)0);
    }
    if (cat) MSG(void, Class, SEL)(cat, sel_registerName("commit"));
}
