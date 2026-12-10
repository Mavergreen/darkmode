#include "ds_occurrence.h"
#include "ds_params.h"
#include "ds_rebind.h"
#include <dlfcn.h>
#include "ds_remap.h"
#include "ds_paint.h"      /* ds_is_active */
#include <ApplicationServices/ApplicationServices.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
typedef struct { CGFloat w, h; } DSSize;   /* NSSize by value */

static char k_dark;   /* the dark copy, kept on the app's tile */
static IMP g_grid_orig;   /* the week view's hour lines, below */
static CGColorRef imp_grid(id self, SEL _cmd);

/* every pixel of an RGBA premultiplied bitmap: lightness inverted, hue and
   alpha kept */
static void remap_pixels(CGContextRef bc, size_t n) {
    unsigned char *p = CGBitmapContextGetData(bc);
    for (size_t i = 0; p && i < n; i++, p += 4) {
        if (!p[3]) continue;
        CGFloat a = p[3] / 255.0;
        ds_rgba in = { p[0] / 255.0 / a, p[1] / 255.0 / a, p[2] / 255.0 / a, 1 };
        ds_rgba o = ds_adaptive_remap(in);
        CGFloat c[3] = { o.r, o.g, o.b };
        for (int k = 0; k < 3; k++) {
            CGFloat v = c[k] < 0 ? 0 : c[k] > 1 ? 1 : c[k];
            p[k] = (unsigned char)(v * a * 255.0 + 0.5);
        }
    }
}

/* Dark copies are of a subclass of NSImage that hands any message it does
   not know to the app's image it was made from: CalendarDraw's tiles are an
   NSImage subclass of their own (a month bar is asked its -fontSmoothingColor),
   and a plain NSImage in its place throws. The copy keeps the app's image;
   the app's image keeps the copy (k_dark). Tiles are CalendarDraw's cached
   ones, kept for good, so the pair is too. */
static char k_own;
static id copy_forward(id self, SEL _cmd, SEL sel) {
    (void)_cmd; (void)sel;
    return objc_getAssociatedObject(self, &k_own);
}
static signed char copy_responds(id self, SEL _cmd, SEL sel) {
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    if (((signed char (*)(struct objc_super *, SEL, SEL))objc_msgSendSuper)(&sup, _cmd, sel)) return 1;
    id own = objc_getAssociatedObject(self, &k_own);
    return own && MSG(signed char, id, SEL, SEL)(own, _cmd, sel);
}
static Class copy_class(void) {
    static Class c;
    if (c) return c;
    Class img = objc_getClass("NSImage");
    if (!img) return 0;
    c = objc_getClass("DSDarkCopyImage");
    if (c) return c;
    c = objc_allocateClassPair(img, "DSDarkCopyImage", 0);
    if (!c) return img;
    class_addMethod(c, sel_registerName("forwardingTargetForSelector:"), (IMP)copy_forward, "@24@0:8:16");
    class_addMethod(c, sel_registerName("respondsToSelector:"), (IMP)copy_responds, "c24@0:8:16");
    objc_registerClassPair(c);
    return c;
}

/* The tile with each pixel's lightness inverted (hue and alpha kept), as a
   new NSImage of the same size in points; NULL if it cannot be read. */
static id dark_copy(id img) {
    void *cg = MSG(void *, id, SEL, void *, id, id)(img, sel_registerName("CGImageForProposedRect:context:hints:"), 0, (id)0, (id)0);
    if (!cg) return (id)0;
    size_t w = CGImageGetWidth((CGImageRef)cg), h = CGImageGetHeight((CGImageRef)cg);
    if (!w || !h || w > 4096 || h > 4096) return (id)0;
    CGColorSpaceRef sp = CGColorSpaceCreateDeviceRGB();
    CGContextRef bc = CGBitmapContextCreate(NULL, w, h, 8, w * 4, sp, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(sp);
    if (!bc) return (id)0;
    CGContextDrawImage(bc, CGRectMake(0, 0, w, h), (CGImageRef)cg);
    remap_pixels(bc, w * h);
    CGImageRef out = CGBitmapContextCreateImage(bc);
    CGContextRelease(bc);
    if (!out) return (id)0;
    DSSize size = MSG(DSSize, id, SEL)(img, sel_registerName("size"));
    id d = MSG(id, id, SEL)((id)copy_class(), sel_registerName("alloc"));
    d = MSG(id, id, SEL, CGImageRef, DSSize)(d, sel_registerName("initWithCGImage:size:"), out, size);
    CGImageRelease(out);
    if (d) objc_setAssociatedObject(d, &k_own, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return d;   /* +1 */
}

/* While active, the dark copy of a tile the app was handed (made once,
   kept on the tile); else the tile itself. */
static id darkened(id img) {
    if (!img || !ds_is_active()) return img;
    id d = objc_getAssociatedObject(img, &k_dark);
    if (d) return d;
    d = dark_copy(img);
    if (!d) return img;
    objc_setAssociatedObject(img, &k_dark, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MSG(void, id, SEL)(d, sel_registerName("release"));
    return d;
}

/* CalendarDraw's class methods that make an event's tile, with their 10.9
   encodings (a method of another shape is left alone). */
static struct { const char *cls, *sel, *enc; IMP orig; } g_rows[] = {
    { "CalDrawImageRendering", "cachedImageForOccurrenceColor:options:", "@32@0:8@16@24", 0 },   /* week boxes */
    { "CalDrawMonthOccurrence", "backgroundImageForColor:selected:needsReply:isStatusMaybe:isAllDay:flatLeft:flatRight:",
      "@48@0:8@16c24c28c32c36c40c44", 0 },                                                       /* month bars */
};
#define NROWS (sizeof g_rows / sizeof g_rows[0])
static id imp_0(id self, SEL _cmd, id color, id options) {
    return darkened(((id (*)(id, SEL, id, id))g_rows[0].orig)(self, _cmd, color, options));
}
static id imp_1(id self, SEL _cmd, id color, char sel, char reply, char maybe, char allday, char fl, char fr) {
    return darkened(((id (*)(id, SEL, id, char, char, char, char, char, char))g_rows[1].orig)(self, _cmd, color, sel, reply, maybe, allday, fl, fr));
}
static const IMP g_imps[] = { (IMP)imp_0, (IMP)imp_1 };
typedef char rows_match[(sizeof g_imps / sizeof g_imps[0]) == NROWS ? 1 : -1];

static void install_faders(void);
static void install_so(void);
static void install_imageviews(void);
static void install_drawn(void);
#define DRAWN_FIX "dm.occurrence.drawn-images.v1"   /* rows {class} */
#define IMGVIEW_FIX "dm.occurrence.image-view.v1"   /* rows {class} */
/* Each installed only in an app whose record lists it: Messages' light
   static images (dm.occurrence.static-image.v1), and Calendar's own drawing,
   CalendarDraw's tiles, its grid, its fades (dm.occurrence.calendar.v1). */
void ds_occurrence_install(void) {
    ds_params_load();
    if (ds_params_has("dm.occurrence.static-image.v1")) install_so();
    if (ds_params_rows(IMGVIEW_FIX)) install_imageviews();
    if (ds_params_rows(DRAWN_FIX)) install_drawn();
    if (!ds_params_has("dm.occurrence.calendar.v1")) return;
    install_faders();
    Class gc = g_grid_orig ? 0 : objc_getClass("CalUIDayLayerGridlineView");
    Method gm = gc ? class_getInstanceMethod(gc, sel_registerName("_backgroundColor")) : 0;
    if (gm && strcmp(method_getTypeEncoding(gm), "^{CGColor=}16@0:8") == 0) {
        g_grid_orig = method_getImplementation(gm);
        if (!class_addMethod(gc, method_getName(gm), (IMP)imp_grid, "^{CGColor=}16@0:8"))
            method_setImplementation(gm, (IMP)imp_grid);
    }
    for (unsigned i = 0; i < NROWS; i++) {
        if (g_rows[i].orig) continue;
        Class c = objc_getClass(g_rows[i].cls);
        Method m = c ? class_getClassMethod(c, sel_registerName(g_rows[i].sel)) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), g_rows[i].enc) != 0) continue;
        g_rows[i].orig = method_setImplementation(m, g_imps[i]);
    }
}

/* Calendar's week-view hour lines: CalUIDayLayerGridlineView fills its layer
   with -_backgroundColor, a pattern CGColor (light lines on clear) made by
   +[NSColor colorWithPatternImage:] and cached per colour key. While active
   it answers the same pattern remapped: the pattern's own image (in pixels,
   from +[NSColor colorWithCGColor:]) through dark_copy, sized back to points
   by the window's scale, made a pattern the same way. One per (pattern,
   scale), kept with the app's pattern so the address cannot be reused. Its
   updateLayer asks only when its height or colour key changes, so a switch
   swaps the pattern on the layer itself, either way. */
static CFMutableDictionaryRef g_grid_dark;   /* "<pattern>@<scale>" -> dark CGColor */

static CGColorRef dark_pattern(CGColorRef pat, CGFloat scale) {
    id nc = MSG(id, id, SEL, CGColorRef)((id)objc_getClass("NSColor"), sel_registerName("colorWithCGColor:"), pat);
    id space = nc ? MSG(id, id, SEL)(nc, sel_registerName("colorSpaceName")) : (id)0;
    if (!space || !CFEqual((CFTypeRef)space, CFSTR("NSPatternColorSpace"))) return 0;
    id img = MSG(id, id, SEL)(nc, sel_registerName("patternImage"));
    id d = img ? dark_copy(img) : (id)0;   /* +1, the image's size (its pixels) */
    if (!d) return 0;
    DSSize px = MSG(DSSize, id, SEL)(d, sel_registerName("size"));
    DSSize pt = { px.w / scale, px.h / scale };
    MSG(void, id, SEL, DSSize)(d, sel_registerName("setSize:"), pt);
    id color = MSG(id, id, SEL, id)((id)objc_getClass("NSColor"), sel_registerName("colorWithPatternImage:"), d);
    CGColorRef dark = color ? CGColorRetain(MSG(CGColorRef, id, SEL)(color, sel_registerName("CGColor"))) : 0;
    MSG(void, id, SEL)(d, sel_registerName("release"));
    return dark;   /* +1 */
}

static CFMutableDictionaryRef g_grid_own;   /* dark CGColor (by address) -> the app's pattern */

static CGFloat window_scale(id view) {
    id win = MSG(id, id, SEL)(view, sel_registerName("window"));
    CGFloat scale = win ? MSG(CGFloat, id, SEL)(win, sel_registerName("backingScaleFactor")) : 1;
    return scale < 1 ? 1 : scale;
}

/* the dark copy of one of the app's patterns, made once; 0 if it has none */
static CGColorRef dark_for(CGColorRef pat, CGFloat scale) {
    char key[64];
    snprintf(key, sizeof key, "%p@%.0f", (void *)pat, scale);
    CFStringRef k = CFStringCreateWithCString(NULL, key, kCFStringEncodingASCII);
    if (!g_grid_dark) {
        g_grid_dark = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        g_grid_own = CFDictionaryCreateMutable(NULL, 0, NULL, &kCFTypeDictionaryValueCallBacks);
    }
    CGColorRef dark = (CGColorRef)CFDictionaryGetValue(g_grid_dark, k);
    if (!dark && (dark = dark_pattern(pat, scale))) {
        CFDictionarySetValue(g_grid_dark, k, dark);   /* kept for good */
        CFDictionarySetValue(g_grid_own, dark, pat);  /* and the app's, so its address is not reused */
        CGColorRelease(dark);
    }
    CFRelease(k);
    return dark;
}

static CGColorRef imp_grid(id self, SEL _cmd) {
    CGColorRef pat = ((CGColorRef (*)(id, SEL))g_grid_orig)(self, _cmd);
    if (!pat || !ds_is_active() || !CGColorGetPattern(pat)) return pat;
    CGColorRef dark = dark_for(pat, window_scale(self));
    return dark ? dark : pat;
}

/* after a switch: the layer's pattern swapped for its dark copy, or back */
static void swap_grid(id view) {
    id layer = MSG(id, id, SEL)(view, sel_registerName("layer"));
    CGColorRef cur = layer ? MSG(CGColorRef, id, SEL)(layer, sel_registerName("backgroundColor")) : 0;
    if (!cur || !CGColorGetPattern(cur)) return;
    CGColorRef own = g_grid_own ? (CGColorRef)CFDictionaryGetValue(g_grid_own, cur) : 0;
    CGColorRef want = ds_is_active() ? (own ? cur : dark_for(cur, window_scale(view))) : (own ? own : cur);
    if (want && want != cur) MSG(void, id, SEL, CGColorRef)(layer, sel_registerName("setBackgroundColor:"), want);
}

/* Calendar's faders: white-to-clear images (over the time column's ends,
   the all-day area) that a CalUILayerBackedView shows from its _image ivar
   in updateLayer. While active, and only for these names, the ivar holds the
   image's dark copy for the length of that call (a fade to the dark grid),
   then the app's own again. Their redraw policy is Never, so a switch calls
   their own updateLayer. */
static const char *const g_faders[] = {
    "timeLineFaderWhiteTop", "timeLineFaderWhiteBottom", "EventFaderTop", "WhiteGradient",
};
static IMP g_fader_orig;
static Ivar g_fader_iv;

/* Messages' SOStaticImageView has the same shape (an _image its updateLayer
   shows, redraw policy Never) and shows its own artwork: the sign-in
   backdrop, scroll-edge fades, separators. Any of those that is mostly
   light (alpha-weighted lightness over 0.6) is darkened. */
static IMP g_so_orig;
static Ivar g_so_iv;
static char k_light;   /* on the image: kCFBooleanTrue or False, once measured */
static int mostly_light(id img) {
    id seen = objc_getAssociatedObject(img, &k_light);
    if (seen) return seen == (id)kCFBooleanTrue;
    void *cg = MSG(void *, id, SEL, void *, id, id)(img, sel_registerName("CGImageForProposedRect:context:hints:"), 0, (id)0, (id)0);
    int light = 0;
    unsigned char px[16 * 16 * 4] = { 0 };
    CGColorSpaceRef sp = cg ? CGColorSpaceCreateDeviceRGB() : 0;
    CGContextRef bc = sp ? CGBitmapContextCreate(px, 16, 16, 8, 64, sp, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : 0;
    if (sp) CGColorSpaceRelease(sp);
    if (bc) {
        CGContextDrawImage(bc, CGRectMake(0, 0, 16, 16), (CGImageRef)cg);
        CGContextRelease(bc);
        double sum = 0, wsum = 0;   /* premultiplied: r+g+b over 3*alpha is the lightness */
        for (int i = 0; i < 16 * 16; i++) { sum += (px[4*i] + px[4*i+1] + px[4*i+2]) / 3.0; wsum += px[4*i+3]; }
        light = wsum > 0 && sum / wsum > 0.6;
    }
    objc_setAssociatedObject(img, &k_light, light ? (id)kCFBooleanTrue : (id)kCFBooleanFalse, OBJC_ASSOCIATION_ASSIGN);
    return light;
}
static id so_image(id view) {
    id img = object_getIvar(view, g_so_iv);
    return img && mostly_light(img) ? img : (id)0;
}
static void imp_so_update(id self, SEL _cmd) {
    id own = ds_is_active() ? so_image(self) : (id)0;
    id dark = own ? darkened(own) : (id)0;
    if (dark && dark != own) object_setIvar(self, g_so_iv, dark);
    ((void (*)(id, SEL))g_so_orig)(self, _cmd);
    if (dark && dark != own) object_setIvar(self, g_so_iv, own);
}
static void install_so(void) {
    if (g_so_orig) return;
    Class c = objc_getClass("SOStaticImageView");
    Ivar iv = c ? class_getInstanceVariable(c, "_image") : 0;
    Method m = c ? class_getInstanceMethod(c, sel_registerName("updateLayer")) : 0;
    if (!iv || !m || strcmp(ivar_getTypeEncoding(iv), "@\"NSImage\"") != 0
        || strcmp(method_getTypeEncoding(m), "v16@0:8") != 0) return;
    g_so_iv = iv;
    g_so_orig = method_getImplementation(m);
    if (!class_addMethod(c, method_getName(m), (IMP)imp_so_update, "v16@0:8"))
        method_setImplementation(m, (IMP)imp_so_update);
}

/* Image views that show a dark glyph of their own (System Preferences' Sound
   pane: its speakers, AppleSound_ClickableImage, dark grey on the dark
   window; Mojave's are light): fix dm.occurrence.image-view.v1, rows
   {class}. While active, a listed view whose image is mostly dark
   (alpha-weighted lightness under 0.45) draws its lightness-inverted copy
   (darkened(): hue and alpha kept), where its cell would draw the image.
   Anything else draws as it does. */
typedef struct { CGFloat x, y, w, h; } DSRect_;
static struct { const char *cls; IMP orig; } g_iv[DS_FIX_ROWS];
static unsigned NIV;
static char k_darkglyph;   /* on the image: kCFBooleanTrue or False, once measured */
static int mostly_dark(id img) {
    id seen = objc_getAssociatedObject(img, &k_darkglyph);
    if (seen) return seen == (id)kCFBooleanTrue;
    void *cg = MSG(void *, id, SEL, void *, id, id)(img, sel_registerName("CGImageForProposedRect:context:hints:"), 0, (id)0, (id)0);
    int dark = 0;
    unsigned char px[16 * 16 * 4] = { 0 };
    CGColorSpaceRef sp = cg ? CGColorSpaceCreateDeviceRGB() : 0;
    CGContextRef bc = sp ? CGBitmapContextCreate(px, 16, 16, 8, 64, sp, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : 0;
    if (sp) CGColorSpaceRelease(sp);
    if (bc) {
        CGContextDrawImage(bc, CGRectMake(0, 0, 16, 16), (CGImageRef)cg);
        CGContextRelease(bc);
        double sum = 0, wsum = 0;
        for (int i = 0; i < 16 * 16; i++) { sum += (px[4*i] + px[4*i+1] + px[4*i+2]) / 3.0; wsum += px[4*i+3]; }
        dark = wsum > 0 && sum / wsum < 0.45;
    }
    objc_setAssociatedObject(img, &k_darkglyph, dark ? (id)kCFBooleanTrue : (id)kCFBooleanFalse, OBJC_ASSOCIATION_ASSIGN);
    return dark;
}
static void imp_iv_draw(id self, SEL _cmd, DSRect_ r) {
    IMP orig = 0;
    for (unsigned i = 0; i < NIV && !orig; i++) {
        Class c = g_iv[i].orig ? objc_getClass(g_iv[i].cls) : 0;
        if (c && MSG(signed char, id, SEL, Class)(self, sel_registerName("isKindOfClass:"), c)) orig = g_iv[i].orig;
    }
    if (!orig) return;
    id img = ds_is_active() ? MSG(id, id, SEL)(self, sel_registerName("image")) : (id)0;
    id cell = img ? MSG(id, id, SEL)(self, sel_registerName("cell")) : (id)0;
    if (cell && mostly_dark(img)) {
        id light = darkened(img);   /* lightness inverted: a dark glyph comes out light */
        if (light && light != img) {
            DSRect_ b = { 0, 0, 0, 0 }, ir = { 0, 0, 0, 0 };
            ((void (*)(DSRect_ *, id, SEL))objc_msgSend_stret)(&b, self, sel_registerName("bounds"));
            ((void (*)(DSRect_ *, id, SEL, DSRect_))objc_msgSend_stret)(&ir, cell, sel_registerName("imageRectForBounds:"), b);
            DSRect_ zero = { 0, 0, 0, 0 };
            MSG(void, id, SEL, DSRect_, DSRect_, unsigned long, CGFloat, signed char, id)(light,
                sel_registerName("drawInRect:fromRect:operation:fraction:respectFlipped:hints:"), ir, zero, 2 /* source over */, 1.0, 1, (id)0);
            return;
        }
    }
    ((void (*)(id, SEL, DSRect_))orig)(self, _cmd, r);
}
static void install_imageviews(void) {
    for (unsigned i = 0; i < ds_params_rows(IMGVIEW_FIX) && NIV < DS_FIX_ROWS; i++) {
        const char *c = ds_params_get(IMGVIEW_FIX, i, "class");
        unsigned k;
        for (k = 0; k < NIV && strcmp(g_iv[k].cls, c ? c : ""); k++) {}
        if (c && k == NIV) g_iv[NIV++].cls = c;
    }
    for (unsigned i = 0; i < NIV; i++) {
        if (g_iv[i].orig) continue;
        Class c = objc_getClass(g_iv[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName("drawRect:")) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16") != 0) continue;
        g_iv[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), (IMP)imp_iv_draw, method_getTypeEncoding(m)))
            method_setImplementation(m, (IMP)imp_iv_draw);
    }
}

/* Views that paint their background from images of their own, light, with
   NSDrawThreePartImage (Safari's address field, UnifiedField: its PNG caps and
   fill, white with a grey edge): fix dm.occurrence.drawn-images.v1, rows
   {class}. While a listed view's -drawRect: runs active, the three images it
   hands NSDrawThreePartImage are their lightness-inverted copies (darkened():
   hue and alpha kept), a dark field with a light edge; its own images never
   change. Its -drawLayer:inContext:, if it is layer-backed, likewise. NSDrawThreePartImage is AppKit's, called through the app's stubs:
   rebound (ds_rebind). */
typedef void (*three_part_fn)(DSRect_, id, id, id, signed char, unsigned long, CGFloat, signed char);
static three_part_fn g_three_part;
static struct { const char *cls; IMP orig; } g_drawn[DS_FIX_ROWS];
static unsigned NDRAWN;
static int g_in_drawn;   /* main thread only, as drawing is */
static void imp_drawn_draw(id self, SEL _cmd, DSRect_ r) {
    IMP orig = 0;
    for (unsigned i = 0; i < NDRAWN && !orig; i++) {
        Class c = g_drawn[i].orig ? objc_getClass(g_drawn[i].cls) : 0;
        if (c && MSG(signed char, id, SEL, Class)(self, sel_registerName("isKindOfClass:"), c)) orig = g_drawn[i].orig;
    }
    if (!orig) return;
    g_in_drawn++;
    ((void (*)(id, SEL, DSRect_))orig)(self, _cmd, r);
    g_in_drawn--;
}
/* a layer-backed one (Safari's field is) draws through -drawLayer:inContext: */
static IMP g_drawn_layer[DS_FIX_ROWS];
static void imp_drawn_layer(id self, SEL _cmd, id layer, void *ctx) {
    IMP orig = 0;
    for (unsigned i = 0; i < NDRAWN && !orig; i++) {
        Class c = g_drawn_layer[i] ? objc_getClass(g_drawn[i].cls) : 0;
        if (c && MSG(signed char, id, SEL, Class)(self, sel_registerName("isKindOfClass:"), c)) orig = g_drawn_layer[i];
    }
    if (!orig) return;
    g_in_drawn++;
    ((void (*)(id, SEL, id, void *))orig)(self, _cmd, layer, ctx);
    g_in_drawn--;
}
static void my_three_part(DSRect_ f, id a, id b, id c, signed char vert, unsigned long op, CGFloat frac, signed char flip) {
    if (g_in_drawn && ds_is_active()) { a = darkened(a); b = darkened(b); c = darkened(c); }
    g_three_part(f, a, b, c, vert, op, frac, flip);
}
static void install_drawn(void) {
    for (unsigned i = 0; i < ds_params_rows(DRAWN_FIX) && NDRAWN < DS_FIX_ROWS; i++) {
        const char *c = ds_params_get(DRAWN_FIX, i, "class");
        unsigned k;
        for (k = 0; k < NDRAWN && strcmp(g_drawn[k].cls, c ? c : ""); k++) {}
        if (c && k == NDRAWN) g_drawn[NDRAWN++].cls = c;
    }
    if (!g_three_part) {
        g_three_part = (three_part_fn)dlsym(RTLD_DEFAULT, "NSDrawThreePartImage");
        if (!g_three_part) return;
        ds_rebind_symbol("NSDrawThreePartImage", (void *)my_three_part);
    }
    for (unsigned i = 0; i < NDRAWN; i++) {
        if (g_drawn[i].orig) continue;
        Class c = objc_getClass(g_drawn[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName("drawRect:")) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16") != 0) continue;
        g_drawn[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), (IMP)imp_drawn_draw, method_getTypeEncoding(m)))
            method_setImplementation(m, (IMP)imp_drawn_draw);
        Method l = class_getInstanceMethod(c, sel_registerName("drawLayer:inContext:"));
        if (l && strcmp(method_getTypeEncoding(l), "v32@0:8@16^{CGContext=}24") == 0) {
            g_drawn_layer[i] = method_getImplementation(l);
            if (!class_addMethod(c, method_getName(l), (IMP)imp_drawn_layer, method_getTypeEncoding(l)))
                method_setImplementation(l, (IMP)imp_drawn_layer);
        }
    }
}

static id fader_image(id view) {   /* its _image, if one of the faders */
    id img = object_getIvar(view, g_fader_iv);
    id name = img ? MSG(id, id, SEL)(img, sel_registerName("name")) : (id)0;
    const char *n = name ? MSG(const char *, id, SEL)(name, sel_registerName("UTF8String")) : 0;
    for (unsigned i = 0; n && i < sizeof g_faders / sizeof g_faders[0]; i++)
        if (strcmp(n, g_faders[i]) == 0) return img;
    return (id)0;
}
static void imp_fader_update(id self, SEL _cmd) {
    id own = ds_is_active() ? fader_image(self) : (id)0;
    id dark = own ? darkened(own) : (id)0;
    if (dark && dark != own) object_setIvar(self, g_fader_iv, dark);
    ((void (*)(id, SEL))g_fader_orig)(self, _cmd);
    if (dark && dark != own) object_setIvar(self, g_fader_iv, own);
}
static void install_faders(void) {
    if (g_fader_orig) return;
    Class c = objc_getClass("CalUILayerBackedView");
    Ivar iv = c ? class_getInstanceVariable(c, "_image") : 0;
    Method m = c ? class_getInstanceMethod(c, sel_registerName("updateLayer")) : 0;
    if (!iv || !m || strcmp(ivar_getTypeEncoding(iv), "@\"NSImage\"") != 0
        || strcmp(method_getTypeEncoding(m), "v16@0:8") != 0) return;
    g_fader_iv = iv;
    g_fader_orig = method_getImplementation(m);
    if (!class_addMethod(c, method_getName(m), (IMP)imp_fader_update, "v16@0:8"))
        method_setImplementation(m, (IMP)imp_fader_update);
}

static void mark_views(id v, Class grid, Class faded) {
    if (!v) return;
    Class so = g_so_orig ? objc_getClass("SOStaticImageView") : 0;
    if (so && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), so) && so_image(v))
        MSG(void, id, SEL)(v, sel_registerName("updateLayer"));   /* its redraw policy is Never */
    Class dot = g_rows[1].orig ? objc_getClass("CalUIDotOccurrence") : 0;
    if (dot && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), dot)
        && MSG(char, id, SEL, SEL)(v, sel_registerName("respondsToSelector:"), sel_registerName("refreshAppearance"))) {
        /* a month bar: its image again, then onto its layer (redraw policy Never) */
        MSG(void, id, SEL)(v, sel_registerName("refreshAppearance"));
        MSG(void, id, SEL)(v, sel_registerName("updateLayer"));
    } else if (grid && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), grid)) {
        swap_grid(v);
        MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    } else if (faded && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), faded) && fader_image(v))
        MSG(void, id, SEL)(v, sel_registerName("updateLayer"));   /* its redraw policy is Never */
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long j = 0; j < n; j++)
        mark_views(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), j), grid, faded);
}

void ds_occurrence_apply(void) {
    ds_occurrence_install();
    Class c = g_grid_orig ? objc_getClass("CalUIDayLayerGridlineView") : 0;
    Class f = g_fader_orig ? objc_getClass("CalUILayerBackedView") : 0;
    Class appc = objc_getClass("NSApplication");
    if ((!c && !f && !g_rows[1].orig && !g_so_orig) || !appc) return;
    id app = MSG(id, Class, SEL)(appc, sel_registerName("sharedApplication"));
    id wins = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long n = wins ? MSG(unsigned long, id, SEL)(wins, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) {
        id cv = MSG(id, id, SEL)(MSG(id, id, SEL, unsigned long)(wins, sel_registerName("objectAtIndex:"), i), sel_registerName("contentView"));
        mark_views(cv, c, f);
    }
}
