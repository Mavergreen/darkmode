#include "ds_occurrence.h"
#include "ds_params.h"
#include "ds_rebind.h"
#include <dlfcn.h>
#include <pthread.h>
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
static int remap_pixels(CGContextRef bc, size_t n) {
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
    return 1;
}

/* Art in a glow (Messages' sign-in: grey art, opaque, in white at alpha 0.4
   and under, to engrave on its light pane): the white taken out, the art
   lifted 15% toward white, as Mojave draws it on a dark pane (171,176,190 to
   10.9's 153,160,179). A translucent pixel is art over white: with alpha a,
   premultiplied lightness P and the art's own lightness C (its opaque pixels'
   mean), the art's share is (a - P) / (1 - C). Not a glow (under a tenth of
   its pixels translucent near-white): left alone, 0. */
static int unglow_pixels(CGContextRef bc, size_t n) {
    unsigned char *p = CGBitmapContextGetData(bc);
    if (!p) return 0;
    size_t seen = 0, glow = 0, solid = 0; double csum = 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char *q = p + 4 * i;
        if (!q[3]) continue;
        seen++;
        double l = (q[0] + q[1] + q[2]) / 3.0;
        if (q[3] >= 250) { solid++; csum += l / q[3]; }
        else if (q[3] <= 128 && l > 0.9 * q[3]) glow++;
    }
    if (!solid || glow * 10 < seen) return 0;
    double c = csum / solid;
    if (c > 0.95) return 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char *q = p + 4 * i;
        if (!q[3]) continue;
        double a = q[3] / 255.0, k = a;
        if (q[3] < 250) {
            double l = (q[0] + q[1] + q[2]) / 3.0 / 255.0;
            k = (a - l) / (1 - c);
            k = k < 0 ? 0 : k > a ? a : k;
        }
        for (int j = 0; j < 3; j++) {
            double v = q[j] / 255.0 - (a - k);
            v = v < 0 ? 0 : v > k ? k : v;
            v += 0.15 * (k - v);
            q[j] = (unsigned char)(v * 255.0 + 0.5);
        }
        q[3] = (unsigned char)(k * 255.0 + 0.5);
    }
    return 1;
}

/* Marks in a logo (Internet Accounts' providers): a dark one white, as
   Mojave's own logos are (Aol., YAHOO!, iCloud's name), the coloured ones
   kept. By luminance (Rec. 709), not lightness: Yahoo's purple (at most 0.14)
   goes, Google's darkest green (0.27), Facebook's blue (0.33), Exchange's
   (0.37) stay. White at 0.21 and under, ramped to none at 0.26. */
static int ink_pixels(CGContextRef bc, size_t n) {
    unsigned char *p = CGBitmapContextGetData(bc);
    int changed = 0;
    for (size_t i = 0; p && i < n; i++, p += 4) {
        if (!p[3]) continue;
        double y = (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) / p[3];
        double t = (0.26 - y) / 0.05;
        if (t <= 0) continue;
        if (t > 1) t = 1;
        for (int k = 0; k < 3; k++) p[k] = (unsigned char)(p[k] + t * (p[3] - p[k]) + 0.5);
        changed = 1;
    }
    return changed;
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
   new NSImage of the same size in points; NULL if it cannot be read. Or
   with another of the transforms above: NULL too if it leaves it alone. */
static id recolor_copy(id img, int (*fn)(CGContextRef, size_t)) {
    void *cg = MSG(void *, id, SEL, void *, id, id)(img, sel_registerName("CGImageForProposedRect:context:hints:"), 0, (id)0, (id)0);
    if (!cg) return (id)0;
    size_t w = CGImageGetWidth((CGImageRef)cg), h = CGImageGetHeight((CGImageRef)cg);
    if (!w || !h || w > 4096 || h > 4096) return (id)0;
    CGColorSpaceRef sp = CGColorSpaceCreateDeviceRGB();
    CGContextRef bc = CGBitmapContextCreate(NULL, w, h, 8, w * 4, sp, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(sp);
    if (!bc) return (id)0;
    CGContextDrawImage(bc, CGRectMake(0, 0, w, h), (CGImageRef)cg);
    if (!fn(bc, w * h)) { CGContextRelease(bc); return (id)0; }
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
static id dark_copy(id img) { return recolor_copy(img, remap_pixels); }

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
static void install_dir(void);
static void install_layerimg(void);
static void install_letterpress(void);
static void lp_apply_all(void);
static void install_twin(void);
static void twin_apply_all(void);
#define TWIN_FIX "dm.occurrence.dark-twin.v1"   /* rows {class} */
#define LETTERPRESS_FIX "dm.occurrence.letterpress.v1" /* rows {class} */
#define DRAWN_FIX "dm.occurrence.drawn-images.v2"   /* rows {class} */
#define DIR_FIX "dm.occurrence.image-draw.v1"   /* rows {class, selector, within} */
#define LAYERIMG_FIX "dm.occurrence.layer-image.v1" /* rows {class} */
#define ART_FIX "dm.occurrence.image-art.v1"   /* rows {class, how} */
#define IMGVIEW_FIX "dm.occurrence.image-view.v1"   /* rows {class} */
/* Each installed only in an app whose record lists it: Messages' light
   static images (dm.occurrence.static-image.v1), and Calendar's own drawing,
   CalendarDraw's tiles, its grid, its fades (dm.occurrence.calendar.v1). */
void ds_occurrence_install(void) {
    ds_params_load();
    if (ds_params_has("dm.occurrence.static-image.v1")) install_so();
    if (ds_params_rows(IMGVIEW_FIX)) install_imageviews();
    if (ds_params_rows(DRAWN_FIX)) install_drawn();
    if (ds_params_rows(DIR_FIX)) install_dir();
    if (ds_params_rows(LAYERIMG_FIX) || ds_params_rows(ART_FIX)) install_layerimg();
    if (ds_params_rows(LETTERPRESS_FIX)) install_letterpress();
    if (ds_params_rows(TWIN_FIX)) install_twin();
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
int ds_occurrence_inside_darkened(id view) {
    if (!g_so_orig || !ds_is_active()) return 0;
    Class so = objc_getClass("SOStaticImageView");
    for (id v = view; v; v = MSG(id, id, SEL)(v, sel_registerName("superview")))
        if (MSG(signed char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), so)) {
            /* its own light picture, or (while its updateLayer runs) the
               dark copy standing in for it */
            id img = object_getIvar(v, g_so_iv);
            if (img && (objc_getAssociatedObject(img, &k_own) || mostly_light(img))) return 1;
        }
    return 0;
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
   fill, white with a grey edge) or NSDrawNinePartImage (Calculator's display,
   LCDBackgroundView: nine pale yellow TIFFs): fix
   dm.occurrence.drawn-images.v2, rows {class}. While a listed view's
   -drawRect: runs active, the images it hands either function are their
   lightness-inverted copies (darkened():
   hue and alpha kept), a dark field with a light edge; its own images never
   change. Its -drawLayer:inContext:, if it is layer-backed, likewise. Both
   functions are AppKit's, called through the app's stubs: rebound (ds_rebind). */
typedef void (*three_part_fn)(DSRect_, id, id, id, signed char, unsigned long, CGFloat, signed char);
static three_part_fn g_three_part;
typedef void (*nine_part_fn)(DSRect_, id, id, id, id, id, id, id, id, id, unsigned long, CGFloat, signed char);
static nine_part_fn g_nine_part;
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
static void my_nine_part(DSRect_ f, id tl, id t, id tr, id l, id c, id r, id bl, id b, id br,
                         unsigned long op, CGFloat frac, signed char flip) {
    if (g_in_drawn && ds_is_active()) {
        tl = darkened(tl); t = darkened(t); tr = darkened(tr); l = darkened(l); c = darkened(c);
        r = darkened(r); bl = darkened(bl); b = darkened(b); br = darkened(br);
    }
    g_nine_part(f, tl, t, tr, l, c, r, bl, b, br, op, frac, flip);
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
    if (!g_nine_part) {
        g_nine_part = (nine_part_fn)dlsym(RTLD_DEFAULT, "NSDrawNinePartImage");
        if (g_nine_part) ds_rebind_symbol("NSDrawNinePartImage", (void *)my_nine_part);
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

/* Views that paint themselves with light images of their own through
   NSImage's own methods (Automator's bottom bars, AMGlossyStatusView, one
   glossy image; the buttons on them; its splitters and their handle): fix
   dm.occurrence.image-draw.v1, rows {class, selector, within}. While a
   listed view's method runs active (selector: drawRect:, or another of its
   type, as drawDividerInRect:), an image it draws is its lightness-inverted
   copy (darkened()); its own image never changes. Only a view that sits
   inside one of the class within names (NSView: anywhere; a record's rows
   carry every key). Only into the
   context the method was called in: a cell that composes an image off
   screen first (AMImagePopUpButtonCell) is inverted once, when drawn.
   Apart from drawn-images: the views listed there may draw glyphs of
   their own this way. */
typedef void (*img_rect_fn)(id, SEL, DSRect_, DSRect_, unsigned long, CGFloat);
typedef void (*img_hints_fn)(id, SEL, DSRect_, DSRect_, unsigned long, CGFloat, signed char, id);
typedef void (*img_point_fn)(id, SEL, CGPoint, unsigned long);
#define DIR_DRAW_ENC "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"
static img_rect_fn g_img_rect;
static img_hints_fn g_img_hints;
static img_point_fn g_img_point;
static struct { const char *cls, *sel, *within; IMP orig; } g_dir[DS_FIX_ROWS];
static unsigned NDIR;
static void *g_dir_ctx;   /* the listed method's context, else NULL; main thread only */
static void *cur_ctx(void) {
    id c = MSG(id, id, SEL)((id)objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
    return c ? MSG(void *, id, SEL)(c, sel_registerName("graphicsPort")) : NULL;
}
static id dir_image(id img) {
    return g_dir_ctx && pthread_main_np() && cur_ctx() == g_dir_ctx ? darkened(img) : img;
}
/* the context is put by while the copy draws: what it calls in turn is not the view's */
static void imp_img_rect(id self, SEL _cmd, DSRect_ to, DSRect_ from, unsigned long op, CGFloat f) {
    if (!g_dir_ctx || !pthread_main_np()) { g_img_rect(self, _cmd, to, from, op, f); return; }
    id d = dir_image(self); void *was = g_dir_ctx; g_dir_ctx = NULL;
    g_img_rect(d, _cmd, to, from, op, f);
    g_dir_ctx = was;
}
static void imp_img_hints(id self, SEL _cmd, DSRect_ to, DSRect_ from, unsigned long op, CGFloat f, signed char fl, id h) {
    if (!g_dir_ctx || !pthread_main_np()) { g_img_hints(self, _cmd, to, from, op, f, fl, h); return; }
    id d = dir_image(self); void *was = g_dir_ctx; g_dir_ctx = NULL;
    g_img_hints(d, _cmd, to, from, op, f, fl, h);
    g_dir_ctx = was;
}
static void imp_img_point(id self, SEL _cmd, CGPoint p, unsigned long op) {
    if (!g_dir_ctx || !pthread_main_np()) { g_img_point(self, _cmd, p, op); return; }
    id d = dir_image(self); void *was = g_dir_ctx; g_dir_ctx = NULL;
    g_img_point(d, _cmd, p, op);
    g_dir_ctx = was;
}
static int is_kind(id v, const char *cls) {
    Class c = objc_getClass(cls);
    return c && MSG(signed char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c);
}
static int is_within(id v, const char *cls) {
    for (v = MSG(id, id, SEL)(v, sel_registerName("superview")); v; v = MSG(id, id, SEL)(v, sel_registerName("superview")))
        if (is_kind(v, cls)) return 1;
    return 0;
}
static void imp_dir_draw(id self, SEL _cmd, DSRect_ r) {
    IMP orig = 0;
    int on = 0;
    for (unsigned i = 0; i < NDIR; i++) {
        if (strcmp(g_dir[i].sel, sel_getName(_cmd)) || !is_kind(self, g_dir[i].cls)) continue;
        if (!orig) orig = g_dir[i].orig;
        if (!on && ds_is_active()) on = !g_dir[i].within || is_within(self, g_dir[i].within);
    }
    if (!orig) return;
    void *was = g_dir_ctx;
    g_dir_ctx = on ? cur_ctx() : NULL;   /* a view drawn inside another answers for itself */
    ((void (*)(id, SEL, DSRect_))orig)(self, _cmd, r);
    g_dir_ctx = was;
}
static void hook_image(const char *sel, const char *enc, IMP mine, IMP *orig) {
    Method m = *orig ? 0 : class_getInstanceMethod(objc_getClass("NSImage"), sel_registerName(sel));
    if (!m || strcmp(method_getTypeEncoding(m), enc) != 0) return;
    *orig = method_getImplementation(m);   /* first: another thread may be drawing */
    method_setImplementation(m, mine);
}
static void install_dir(void) {
    static int loaded;
    for (unsigned i = 0; !loaded && i < ds_params_rows(DIR_FIX) && NDIR < DS_FIX_ROWS; i++) {
        const char *c = ds_params_get(DIR_FIX, i, "class"), *s = ds_params_get(DIR_FIX, i, "selector");
        if (!c) continue;
        g_dir[NDIR].cls = c; g_dir[NDIR].sel = s ? s : "drawRect:";
        g_dir[NDIR++].within = ds_params_get(DIR_FIX, i, "within");
    }
    loaded = 1;
    for (unsigned i = 0; i < NDIR; i++) {
        if (g_dir[i].orig) continue;
        Class c = objc_getClass(g_dir[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName(g_dir[i].sel)) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), DIR_DRAW_ENC) != 0) continue;
        if (method_getImplementation(m) == (IMP)imp_dir_draw) continue;   /* a listed superclass's hook: its row has the original */
#define R_ "{CGRect={CGPoint=dd}{CGSize=dd}}"
        hook_image("drawInRect:fromRect:operation:fraction:", "v96@0:8" R_ "16" R_ "48Q80d88", (IMP)imp_img_rect, (IMP *)&g_img_rect);
        hook_image("drawInRect:fromRect:operation:fraction:respectFlipped:hints:", "v108@0:8" R_ "16" R_ "48Q80d88c96@100", (IMP)imp_img_hints, (IMP *)&g_img_hints);
        hook_image("compositeToPoint:operation:", "v40@0:8{CGPoint=dd}16Q32", (IMP)imp_img_point, (IMP *)&g_img_point);
#undef R_
        g_dir[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), (IMP)imp_dir_draw, DIR_DRAW_ENC))
            method_setImplementation(m, (IMP)imp_dir_draw);
    }
}

/* Views whose layer shows an image of their own, light, as its contents
   (Reminders' paper card, RemindersLayerView): fix
   dm.occurrence.layer-image.v1, rows {class}. AppKit wraps an NSImage set as
   a layer's contents in an _NSImageLayerContents (its _image and _scale),
   which hands Core Animation a CGImage from -CA_copyRenderValue. When a
   listed view's layer is given one (-[CALayer setContents:], the layer's
   delegate being the view), its image is marked; while active a marked
   image renders as its lightness-inverted copy (darkened(), made once and
   kept on the image). The app's image never changes. A switch sets each
   listed view's contents again (ds_occurrence_apply), so Core Animation
   asks for the render value anew.
   Fix dm.occurrence.image-art.v1, rows {class, how}, the same with another
   transform: how "unglow" (unglow_pixels: Messages' sign-in art, plain
   NSImageViews) or "ink" (ink_pixels: Internet Accounts' provider logos,
   IANoHitImageView). Its rows match the layer of a listed view's child too:
   a layer-backed image view of 10.9 may show its image on a subview's. An
   image view that is not layer-backed draws its image: its cell does that,
   below (install_artcells). */
/* How a view's image is recoloured: image-view.v1 and layer-image.v1 invert
   it; image-art.v1 rows say "unglow" or "ink". */
enum { LI_INVERT = 1, LI_UNGLOW, LI_INK };
static int art_how(const char *h) { return !h ? 0 : !strcmp(h, "unglow") ? LI_UNGLOW : !strcmp(h, "ink") ? LI_INK : 0; }
/* the image as image-art.v1 shows it: its unglowed or inked copy, made once
   and kept on the image (and the copy keeps the image: kept for good, as
   darkened()'s); the image itself when the transform leaves it alone */
static char k_art[2];
static id art_image(id img, int how) {
    char *key = &k_art[how == LI_INK];
    id c = objc_getAssociatedObject(img, key);
    if (c) return c == (id)kCFNull ? img : c;
    c = recolor_copy(img, how == LI_INK ? ink_pixels : unglow_pixels);   /* +1 */
    objc_setAssociatedObject(img, key, c ? c : (id)kCFNull, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (c) MSG(void, id, SEL)(c, sel_registerName("release"));
    return c ? c : img;
}

static struct { const char *cls; int how; } g_li[2 * DS_FIX_ROWS];
static unsigned NLI;
static IMP g_li_set, g_li_render;
static Ivar g_li_image, g_li_scale;
static char k_li_mark, k_li_dark;
static int li_listed(id v) {
    id up = v ? MSG(id, id, SEL)(v, sel_registerName("superview")) : (id)0;
    for (unsigned i = 0; v && i < NLI; i++) {
        Class c = objc_getClass(g_li[i].cls);
        if (c && MSG(signed char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)) return g_li[i].how;
        if (c && up && g_li[i].how != LI_INVERT && MSG(signed char, id, SEL, Class)(up, sel_registerName("isKindOfClass:"), c)) return g_li[i].how;
    }
    return 0;
}
/* the mark on an image: how, as a constant string (assigned, never freed) */
static id li_mark_for(int how) {
    return how == LI_UNGLOW ? (id)CFSTR("unglow") : how == LI_INK ? (id)CFSTR("ink") : how ? (id)CFSTR("invert") : (id)0;
}
static void imp_li_set(id self, SEL _cmd, id contents) {
    Class k = objc_getClass("_NSImageLayerContents");
    if (contents && k && object_getClass(contents) == k) {
        id d = MSG(id, id, SEL)(self, sel_registerName("delegate"));
        id img = object_getIvar(contents, g_li_image);
        int how = img ? li_listed(d) : 0;
        if (how) objc_setAssociatedObject(img, &k_li_mark, li_mark_for(how), OBJC_ASSOCIATION_ASSIGN);
    }
    ((void (*)(id, SEL, id))g_li_set)(self, _cmd, contents);
}
static void *imp_li_render(id self, SEL _cmd) {
    id img = ds_is_active() ? object_getIvar(self, g_li_image) : (id)0;
    id mark = img ? objc_getAssociatedObject(img, &k_li_mark) : (id)0;
    if (mark) {
        id twin = objc_getAssociatedObject(self, &k_li_dark);
        if (!twin) {
            id dark = mark == li_mark_for(LI_INVERT) ? darkened(img) : art_image(img, mark == li_mark_for(LI_UNGLOW) ? LI_UNGLOW : LI_INK);
            double scale = *(double *)((char *)self + ivar_getOffset(g_li_scale));
            twin = dark != img ? MSG(id, id, SEL, id, double)(MSG(id, Class, SEL)(object_getClass(self), sel_registerName("alloc")),
                                                          sel_registerName("initWithImage:scaleFactor:"), dark, scale) : (id)0;
            if (twin) {
                objc_setAssociatedObject(self, &k_li_dark, twin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                MSG(void, id, SEL)(twin, sel_registerName("release"));
            } else if (mark != li_mark_for(LI_INVERT))   /* nothing to change: not looked at again */
                objc_setAssociatedObject(self, &k_li_dark, twin = (id)kCFNull, OBJC_ASSOCIATION_ASSIGN);
        }
        if (twin && twin != (id)kCFNull) return ((void *(*)(id, SEL))g_li_render)(twin, _cmd);
    }
    return ((void *(*)(id, SEL))g_li_render)(self, _cmd);
}
static void li_add(const char *fix, int how_default) {
    for (unsigned i = 0; i < ds_params_rows(fix) && NLI < 2 * DS_FIX_ROWS; i++) {
        const char *c = ds_params_get(fix, i, "class");
        int how = how_default ? how_default : art_how(ds_params_get(fix, i, "how"));
        unsigned k;
        for (k = 0; k < NLI && strcmp(g_li[k].cls, c ? c : ""); k++) {}
        if (c && how && k == NLI) { g_li[NLI].cls = c; g_li[NLI++].how = how; }
    }
}
static void install_artcells(void);
static void install_layerimg(void) {
    li_add(LAYERIMG_FIX, LI_INVERT);
    li_add(ART_FIX, 0);
    if (ds_params_rows(ART_FIX)) install_artcells();
    if (g_li_set) return;
    Class k = objc_getClass("_NSImageLayerContents"), l = objc_getClass("CALayer");
    Method r = k ? class_getInstanceMethod(k, sel_registerName("CA_copyRenderValue")) : 0,
           s = l ? class_getInstanceMethod(l, sel_registerName("setContents:")) : 0;
    g_li_image = k ? class_getInstanceVariable(k, "_image") : 0;
    g_li_scale = k ? class_getInstanceVariable(k, "_scale") : 0;
    if (!r || !s || !g_li_image || !g_li_scale || strcmp(method_getTypeEncoding(r), "^v16@0:8") != 0
        || strcmp(method_getTypeEncoding(s), "v24@0:8@16") != 0 || strcmp(ivar_getTypeEncoding(g_li_scale), "d") != 0) return;
    g_li_render = method_setImplementation(r, (IMP)imp_li_render);
    g_li_set = method_setImplementation(s, (IMP)imp_li_set);
}

/* Where an image view's cell puts its image. -imageRectForBounds: may be the
   cell's whole frame (Mail's account logos, unscaled at the left of a 156x42
   view: the frame, for an image of 121x27), so the image's own size is scaled
   as the cell says (-imageScaling) and placed by -imageAlignment. */
static DSRect_ image_rect(id view, id cell, id img, DSRect_ b) {
    DSRect_ ir = { 0, 0, 0, 0 };
    ((void (*)(DSRect_ *, id, SEL, DSRect_))objc_msgSend_stret)(&ir, cell, sel_registerName("imageRectForBounds:"), b);
    DSSize sz = MSG(DSSize, id, SEL)(img, sel_registerName("size"));
    unsigned long scaling = MSG(unsigned long, id, SEL)(cell, sel_registerName("imageScaling")),
                  align = MSG(unsigned long, id, SEL)(cell, sel_registerName("imageAlignment"));
    if (sz.w <= 0 || sz.h <= 0 || scaling == 1 /* NSImageScaleAxesIndependently */) return ir;
    CGFloat fit = ir.w / sz.w < ir.h / sz.h ? ir.w / sz.w : ir.h / sz.h, k = 1;
    if (scaling == 0 /* ProportionallyDown */) k = fit < 1 ? fit : 1;
    else if (scaling == 3 /* ProportionallyUpOrDown */) k = fit;
    DSRect_ o = { 0, 0, sz.w * k, sz.h * k };
    int left = align == 2 || align == 4 || align == 6, right = align == 3 || align == 7 || align == 8,
        top = align == 1 || align == 2 || align == 3, bottom = align == 5 || align == 6 || align == 7;
    int flipped = MSG(signed char, id, SEL)(view, sel_registerName("isFlipped"));
    o.x = left ? ir.x : right ? ir.x + ir.w - o.w : ir.x + (ir.w - o.w) / 2;
    o.y = (top && flipped) || (bottom && !flipped) ? ir.y : (top || bottom) ? ir.y + ir.h - o.h : ir.y + (ir.h - o.h) / 2;
    return o;
}
/* Fix dm.occurrence.image-art.v1 (above) for an image view that draws its
   image (Mail's account chooser, IAClickableImageView: not layer-backed):
   -[NSImageCell drawInteriorWithFrame:inView:], while active and in a listed
   view, draws the image's unglowed or inked copy where the cell would put the
   image. The cell, not the view's -drawRect:: a view class given a -drawRect:
   of its own stops showing its image through a layer (Internet Accounts'
   IANoHitImageView did), and the layer path is the one that does those. */
static IMP g_art_cell;
#define ART_CELL_ENC "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48"
static void imp_art_cell(id self, SEL _cmd, DSRect_ frame, id view) {
    int how = ds_is_active() && view ? li_listed(view) : 0;
    id img = how && how != LI_INVERT ? MSG(id, id, SEL)(self, sel_registerName("image")) : (id)0;
    id art = img ? art_image(img, how) : (id)0;
    if (art && art != img) {
        DSRect_ ir = image_rect(view, self, art, frame), zero = { 0, 0, 0, 0 };
        MSG(void, id, SEL, DSRect_, DSRect_, unsigned long, CGFloat, signed char, id)(art,
            sel_registerName("drawInRect:fromRect:operation:fraction:respectFlipped:hints:"), ir, zero, 2 /* source over */, 1.0, 1, (id)0);
        return;
    }
    ((void (*)(id, SEL, DSRect_, id))g_art_cell)(self, _cmd, frame, view);
}
static void install_artcells(void) {
    if (g_art_cell) return;
    Class c = objc_getClass("NSImageCell");
    Method m = c ? class_getInstanceMethod(c, sel_registerName("drawInteriorWithFrame:inView:")) : 0;
    if (!m || strcmp(method_getTypeEncoding(m), ART_CELL_ENC) != 0) return;
    g_art_cell = method_getImplementation(m);
    if (!class_addMethod(c, method_getName(m), (IMP)imp_art_cell, ART_CELL_ENC))
        method_setImplementation(m, (IMP)imp_art_cell);
}
/* a switch: each listed view's layer contents set again (marked anew) */
static void li_reset(id v) {
    if (!v) return;
    if (li_listed(v)) {
        id layer = MSG(id, id, SEL)(v, sel_registerName("layer"));
        id c = layer ? MSG(id, id, SEL)(layer, sel_registerName("contents")) : (id)0;
        if (c) {
            MSG(id, id, SEL)(c, sel_registerName("retain"));
            MSG(void, id, SEL, id)(layer, sel_registerName("setContents:"), (id)0);
            MSG(void, id, SEL, id)(layer, sel_registerName("setContents:"), c);
            MSG(void, id, SEL)(c, sel_registerName("release"));
        }
    }
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) li_reset(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), i));
}

/* Text embossed for light paper (Reminders' card headings,
   LetterpressTextField): its layer's sublayers are the same text several
   times, white highlights and dark offsets round one that masks the
   colour's gradient. On the dark card the white ones are a halo: fix
   dm.occurrence.letterpress.v1, rows {class}. While active, a listed
   view's text sublayers but the one holding a CAGradientLayer are hidden
   (each it hid is marked, and shown again when inactive). Applied when the
   view joins a window and on each switch. */
static struct { const char *cls; IMP orig; } g_lp[DS_FIX_ROWS];
static unsigned NLP;
static int g_lp_on;   /* any row installed */
static char k_lp_hid;
static int lp_listed(id v) {
    for (unsigned i = 0; v && i < NLP; i++) {
        Class c = objc_getClass(g_lp[i].cls);
        if (c && MSG(signed char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)) return 1;
    }
    return 0;
}
static id gradient_in(id layer) {
    Class g = objc_getClass("CAGradientLayer");
    id subs = MSG(id, id, SEL)(layer, sel_registerName("sublayers"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) {
        id l = MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), i);
        if (g && MSG(signed char, id, SEL, Class)(l, sel_registerName("isKindOfClass:"), g)) return l;
    }
    return (id)0;
}
/* the gradient's colours (Reminders' dark reds, 0.3 on the dark card)
   through the remap while active: lighter, hue kept; its own kept on it */
static char k_lp_colors;
static void lp_gradient(id g, int on) {
    id own = objc_getAssociatedObject(g, &k_lp_colors);
    if (!on) {
        if (own) { MSG(void, id, SEL, id)(g, sel_registerName("setColors:"), own); objc_setAssociatedObject(g, &k_lp_colors, (id)0, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    if (own) return;
    id cs = MSG(id, id, SEL)(g, sel_registerName("colors"));
    CFIndex n = cs ? CFArrayGetCount((CFArrayRef)cs) : 0;
    if (!n) return;
    CFMutableArrayRef out = CFArrayCreateMutable(NULL, n, &kCFTypeArrayCallBacks);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    for (CFIndex i = 0; i < n; i++) {
        CGColorRef c = (CGColorRef)CFArrayGetValueAtIndex((CFArrayRef)cs, i);
        const CGFloat *v = CGColorGetComponents(c);
        size_t k = CGColorGetNumberOfComponents(c);
        ds_rgba in = k >= 4 ? (ds_rgba){ v[0], v[1], v[2], v[3] } : k == 2 ? (ds_rgba){ v[0], v[0], v[0], v[1] } : (ds_rgba){ 0, 0, 0, 1 };
        ds_rgba o = ds_adaptive_remap(in);
        CGFloat comp[4] = { o.r, o.g, o.b, in.a };
        CGColorRef d = CGColorCreate(rgb, comp);
        CFArrayAppendValue(out, d);
        CGColorRelease(d);
    }
    CGColorSpaceRelease(rgb);
    objc_setAssociatedObject(g, &k_lp_colors, cs, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MSG(void, id, SEL, id)(g, sel_registerName("setColors:"), (id)out);
    CFRelease(out);
}
static void lp_apply(id v) {
    id root = MSG(id, id, SEL)(v, sel_registerName("layer"));
    id subs = root ? MSG(id, id, SEL)(root, sel_registerName("sublayers")) : (id)0;
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    Class t = objc_getClass("CATextLayer"), ct = objc_getClass("CATransaction");
    if (!n || !t || !ct) return;
    int on = ds_is_active();
    MSG(void, Class, SEL)(ct, sel_registerName("begin"));
    MSG(void, Class, SEL, signed char)(ct, sel_registerName("setDisableActions:"), 1);
    for (unsigned long i = 0; i < n; i++) {
        id l = MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), i);
        if (!MSG(signed char, id, SEL, Class)(l, sel_registerName("isKindOfClass:"), t)) continue;
        id g = gradient_in(l);
        if (g) { lp_gradient(g, on); continue; }
        if (on && !MSG(signed char, id, SEL)(l, sel_registerName("isHidden"))) {
            MSG(void, id, SEL, signed char)(l, sel_registerName("setHidden:"), 1);
            objc_setAssociatedObject(l, &k_lp_hid, (id)kCFBooleanTrue, OBJC_ASSOCIATION_ASSIGN);
        } else if (!on && objc_getAssociatedObject(l, &k_lp_hid)) {
            MSG(void, id, SEL, signed char)(l, sel_registerName("setHidden:"), 0);
            objc_setAssociatedObject(l, &k_lp_hid, (id)0, OBJC_ASSOCIATION_ASSIGN);
        }
    }
    MSG(void, Class, SEL)(ct, sel_registerName("commit"));
}
static void imp_lp_move(id self, SEL _cmd) {
    IMP orig = 0;   /* the nearest listed class's own */
    for (Class c = object_getClass(self); c && !orig; c = class_getSuperclass(c))
        for (unsigned i = 0; i < NLP && !orig; i++)
            if (g_lp[i].orig && strcmp(class_getName(c), g_lp[i].cls) == 0) orig = g_lp[i].orig;
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    lp_apply(self);
}
static void lp_walk(id v) {
    if (!v) return;
    if (lp_listed(v)) lp_apply(v);
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) lp_walk(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), i));
}
static void lp_apply_all(void) {
    if (!g_lp_on) return;
    Class ac = objc_getClass("NSApplication");
    id app = ac ? MSG(id, Class, SEL)(ac, sel_registerName("sharedApplication")) : (id)0;
    id ws = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long nw = ws ? MSG(unsigned long, id, SEL)(ws, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < nw; i++)
        lp_walk(MSG(id, id, SEL)(MSG(id, id, SEL, unsigned long)(ws, sel_registerName("objectAtIndex:"), i), sel_registerName("contentView")));
}
/* each listed class's own -viewDidMoveToWindow, or NSView's added to it */
static void install_letterpress(void) {
    for (unsigned i = 0; i < ds_params_rows(LETTERPRESS_FIX) && NLP < DS_FIX_ROWS; i++) {
        const char *c = ds_params_get(LETTERPRESS_FIX, i, "class");
        unsigned k;
        for (k = 0; k < NLP && strcmp(g_lp[k].cls, c ? c : ""); k++) {}
        if (c && k == NLP) g_lp[NLP++].cls = c;
    }
    for (unsigned i = 0; i < NLP; i++) {
        if (g_lp[i].orig) continue;
        Class c = objc_getClass(g_lp[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName("viewDidMoveToWindow")) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), "v16@0:8") != 0) continue;
        g_lp[i].orig = method_getImplementation(m);   /* its own, or the one it inherits */
        if (!class_addMethod(c, method_getName(m), (IMP)imp_lp_move, "v16@0:8"))
            method_setImplementation(m, (IMP)imp_lp_move);
        g_lp_on = 1;
    }
}

/* A view with a dark style of its own, chosen once (Reminders' scrollers,
   RemindersLegacyScroller -initIsDark:, its art from seven image
   properties: the card's light, the sidebar's dark): fix
   dm.occurrence.dark-twin.v1, rows {class}. While active, a listed view
   made light takes a dark twin's images (one twin per class, made by
   -initIsDark:YES), its own kept on it and given back when inactive.
   Applied when one is made and on each switch. */
static const char *g_twin_props[] = { "trackImage", "knobTop", "knobMid", "knobBot",
                                      "knobTopRollover", "knobMidRollover", "knobBotRollover" };
#define NTWINP (sizeof g_twin_props / sizeof g_twin_props[0])
static struct { const char *cls; IMP orig; id twin; } g_tw[DS_FIX_ROWS];
static unsigned NTW;
static char k_tw_own;
static SEL setter_for(const char *prop) {
    char b[64];
    snprintf(b, sizeof b, "set%c%s:", prop[0] - 32, prop + 1);
    return sel_registerName(b);
}
static int tw_row(id v) {
    for (unsigned i = 0; v && i < NTW; i++) {
        Class c = objc_getClass(g_tw[i].cls);
        if (g_tw[i].orig && c && MSG(signed char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)) return (int)i;
    }
    return -1;
}
static void tw_apply(id v, int row) {
    id own = objc_getAssociatedObject(v, &k_tw_own);
    if (!ds_is_active()) {
        if (!own) return;
        for (unsigned k = 0; k < NTWINP; k++) {
            id img = MSG(id, id, SEL, unsigned long)(own, sel_registerName("objectAtIndex:"), k);
            MSG(void, id, SEL, id)(v, setter_for(g_twin_props[k]), img == (id)kCFNull ? (id)0 : img);
        }
        objc_setAssociatedObject(v, &k_tw_own, (id)0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        if (own || MSG(signed char, id, SEL)(v, sel_registerName("isDark"))) return;
        if (!g_tw[row].twin) {
            id t = MSG(id, id, SEL)((id)object_getClass(v), sel_registerName("alloc"));
            g_tw[row].twin = ((id (*)(id, SEL, signed char))g_tw[row].orig)(t, sel_registerName("initIsDark:"), 1);   /* kept */
            if (!g_tw[row].twin) return;
        }
        CFMutableArrayRef keep = CFArrayCreateMutable(NULL, NTWINP, &kCFTypeArrayCallBacks);
        for (unsigned k = 0; k < NTWINP; k++) {
            id img = MSG(id, id, SEL)(v, sel_registerName(g_twin_props[k]));
            CFArrayAppendValue(keep, img ? (const void *)img : (const void *)kCFNull);
            MSG(void, id, SEL, id)(v, setter_for(g_twin_props[k]), MSG(id, id, SEL)(g_tw[row].twin, sel_registerName(g_twin_props[k])));
        }
        objc_setAssociatedObject(v, &k_tw_own, (id)keep, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CFRelease(keep);
    }
    MSG(void, id, SEL, signed char)(v, sel_registerName("setNeedsDisplay:"), 1);
}
static id imp_tw_init(id self, SEL _cmd, signed char dark) {
    int row = -1;
    for (unsigned i = 0; i < NTW && row < 0; i++) {
        Class c = objc_getClass(g_tw[i].cls);
        if (c && MSG(signed char, id, SEL, Class)(self, sel_registerName("isKindOfClass:"), c)) row = (int)i;
    }
    IMP orig = row >= 0 ? g_tw[row].orig : 0;
    for (unsigned i = 0; i < NTW && !orig; i++) orig = g_tw[i].orig;   /* the hook is only where a row put it */
    id v = ((id (*)(id, SEL, signed char))orig)(self, _cmd, dark);
    if (row < 0) return v;
    if (v && !dark && ds_is_active()) tw_apply(v, row);
    return v;
}
static void tw_walk(id v) {
    if (!v) return;
    int row = tw_row(v);
    if (row >= 0) tw_apply(v, row);
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) tw_walk(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), i));
}
static void twin_apply_all(void) {
    if (!NTW) return;
    Class ac = objc_getClass("NSApplication");
    id app = ac ? MSG(id, Class, SEL)(ac, sel_registerName("sharedApplication")) : (id)0;
    id ws = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long nw = ws ? MSG(unsigned long, id, SEL)(ws, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < nw; i++) {
        id cv = MSG(id, id, SEL)(MSG(id, id, SEL, unsigned long)(ws, sel_registerName("objectAtIndex:"), i), sel_registerName("contentView"));
        tw_walk(cv ? MSG(id, id, SEL)(cv, sel_registerName("superview")) : (id)0);
    }
}
/* only a class that has the shape: -initIsDark:, -isDark, each property's getter and setter */
static void install_twin(void) {
    for (unsigned i = 0; i < ds_params_rows(TWIN_FIX) && NTW < DS_FIX_ROWS; i++) {
        const char *c = ds_params_get(TWIN_FIX, i, "class");
        unsigned k;
        for (k = 0; k < NTW && strcmp(g_tw[k].cls, c ? c : ""); k++) {}
        if (c && k == NTW) g_tw[NTW++].cls = c;
    }
    for (unsigned i = 0; i < NTW; i++) {
        if (g_tw[i].orig) continue;
        Class c = objc_getClass(g_tw[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName("initIsDark:")) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), "@20@0:8c16") != 0
            || !class_respondsToSelector(c, sel_registerName("isDark"))) continue;
        int ok = 1;
        for (unsigned k = 0; k < NTWINP && ok; k++)
            ok = class_respondsToSelector(c, sel_registerName(g_twin_props[k])) && class_respondsToSelector(c, setter_for(g_twin_props[k]));
        if (!ok) continue;
        g_tw[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), (IMP)imp_tw_init, "@20@0:8c16"))
            method_setImplementation(m, (IMP)imp_tw_init);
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
    lp_apply_all();
    twin_apply_all();
    if (g_li_set && NLI) {
        Class ac = objc_getClass("NSApplication");
        id app = ac ? MSG(id, Class, SEL)(ac, sel_registerName("sharedApplication")) : (id)0;
        id ws = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
        unsigned long nw = ws ? MSG(unsigned long, id, SEL)(ws, sel_registerName("count")) : 0;
        for (unsigned long i = 0; i < nw; i++)
            li_reset(MSG(id, id, SEL)(MSG(id, id, SEL, unsigned long)(ws, sel_registerName("objectAtIndex:"), i), sel_registerName("contentView")));
    }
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
