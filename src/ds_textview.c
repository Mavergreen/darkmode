#include "ds_textview.h"
#include "ds_remap.h"
#include "ds_palette.h"
#include "ds_color.h"
#include "ds_paint.h"      /* ds_is_active */
#include <ApplicationServices/ApplicationServices.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <dlfcn.h>

/* GC-NEUTRAL: pure C + objc runtime only. Every hook substitutes colours at
   draw time and only while drawing to the screen; nothing stored is written. */

typedef struct { double x, y, w, h; } ds_rect;        /* NSRect (x86_64) */
typedef struct { unsigned long loc, len; } ds_range;  /* NSRange */

static id ns_string_const(const char *sym) {
    id *p = (id *)dlsym(RTLD_DEFAULT, sym);
    return p ? *p : (id)0;
}

static int remapping(void) {
    if (!ds_is_active()) return 0;
    Class gc = objc_getClass("NSGraphicsContext");
    if (!gc) return 0;
    return ((signed char (*)(Class, SEL))objc_msgSend)(gc, sel_registerName("currentContextDrawingToScreen")) != 0;
}

static id make_color(ds_rgba c) {
    return ((id (*)(Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
        objc_getClass("NSColor"), sel_registerName("colorWithDeviceRed:green:blue:alpha:"),
        c.r, c.g, c.b, c.a);
}

/* Colours our class-method swaps hand out while dark are already display
   colours: remapping them again would flip them back. Apps may convert them
   (e.g. to calibrated white), which shifts values by a few percent, so match
   with a tolerance. Role-specific, so a loose match can never pass an app's
   dark text (or light fill) through unchanged onto a dark page. */
enum { ROLE_FG, ROLE_BG };
static int near_rgba(ds_rgba a, ds_rgba b) {
    CGFloat dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b;
    if (dr < 0) dr = -dr;
    if (dg < 0) dg = -dg;
    if (db < 0) db = -db;
    return dr < 0.04 && dg < 0.04 && db < 0.04;
}
static int is_palette(ds_rgba c, int role) {
    if (role == ROLE_FG) {
        /* our light text colour, possibly after an app or CoreGraphics colour
           conversion: any light neutral grey. Passing light text through is
           always readable on the dark page; dark text never passes. */
        CGFloat mx = c.r > c.g ? (c.r > c.b ? c.r : c.b) : (c.g > c.b ? c.g : c.b);
        CGFloat mn = c.r < c.g ? (c.r < c.b ? c.r : c.b) : (c.g < c.b ? c.g : c.b);
        return near_rgba(c, ds_col_text()) || (mn > 0.8 && mx - mn < 0.05);
    }
    ds_rgba p[] = { ds_col_window(), ds_col_control(), ds_col_field(), ds_col_text_bg(), ds_col_selection() };
    for (unsigned i = 0; i < sizeof p / sizeof *p; i++)
        if (near_rgba(c, p[i])) return 1;
    return 0;
}

/* Display colour for `c`: 1 + *out when it should be substituted (remapped);
   0 when it must pass through (nil, an exact dark-palette colour, or not
   convertible to RGB, e.g. patterns). Catalog colours ARE remapped: an
   instance created before activation resolves to its native light value. */
static int display_rgba(id c, int role, ds_rgba *out) {
    if (!c) return 0;
    id rgbName = ns_string_const("NSDeviceRGBColorSpace");
    id rgb = rgbName ? ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("colorUsingColorSpaceName:"), rgbName) : (id)0;
    if (!rgb) return 0;
    CGFloat r, g, b, a;
    ((void (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
        rgb, sel_registerName("getRed:green:blue:alpha:"), &r, &g, &b, &a);
    ds_rgba in = { r, g, b, a };
    if (is_palette(in, role)) return 0;
    *out = ds_adaptive_remap(in);
    return 1;
}

static id display_color(id c, int role) {
    ds_rgba d;
    return display_rgba(c, role, &d) ? make_color(d) : c;
}

static id black_color(void) {
    return ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSColor"), sel_registerName("blackColor"));
}


static CGContextRef cg_of(id nsctx) {
    return nsctx ? ((CGContextRef (*)(id, SEL))objc_msgSend)(nsctx, sel_registerName("graphicsPort")) : 0;
}

static int is_light(id c) {
    id rgbName = ns_string_const("NSDeviceRGBColorSpace");
    id rgb = (c && rgbName) ? ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("colorUsingColorSpaceName:"), rgbName) : (id)0;
    if (!rgb) return 1;   /* patterns etc.: assume a light page, as before */
    CGFloat r, g, b, a;
    ((void (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
        rgb, sel_registerName("getRed:green:blue:alpha:"), &r, &g, &b, &a);
    ds_rgba v = { r, g, b, a };
    if (is_palette(v, ROLE_BG)) return 1;   /* our dark page: a light page's display colour */
    return (r + g + b) / 3 >= 0.5;
}

/* Should this text view be darkened? Only when what is painted behind its text
   becomes dark: its own light page, or (no page of its own) an enclosing scroll
   view's background, which ds_listbg darkens. A view with no page over some
   light view (a search field's field editor) or an app's own dark page is left
   alone -- remapping its text would put light text on white, or flip a dark
   page light under white text. */
static int view_remaps(id tv) {
    if (!tv) return 0;
    if (((signed char (*)(id, SEL))objc_msgSend)(tv, sel_registerName("drawsBackground")))
        return is_light(((id (*)(id, SEL))objc_msgSend)(tv, sel_registerName("backgroundColor")));
    id sv = ((id (*)(id, SEL))objc_msgSend)(tv, sel_registerName("enclosingScrollView"));
    id clip = sv ? ((id (*)(id, SEL))objc_msgSend)(sv, sel_registerName("contentView")) : (id)0;
    return clip && ((signed char (*)(id, SEL))objc_msgSend)(clip, sel_registerName("drawsBackground"));
}

static id first_text_view(id layoutManager) {
    return ((id (*)(id, SEL))objc_msgSend)(layoutManager, sel_registerName("firstTextView"));
}

/* Dark mode off: a colour we handed out while dark (stored in a view or an
   attribute when it was created) is drawn as the native colour it stands for. */
static id native_for(id ours, int role) {
    Class col = objc_getClass("NSColor");
    if (role == ROLE_FG) return black_color();
    if (ds_color_is_ours(ours) && ours == ds_color(ds_col_selection()))
        return ((id (*)(Class, SEL))objc_msgSend)(col, sel_registerName("selectedTextBackgroundColor"));
    return ((id (*)(Class, SEL))objc_msgSend)(col, sel_registerName("textBackgroundColor"));
}

static void fill_rect_with(id color, ds_rect r) {
    id cur = ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
    CGContextRef cg = cg_of(cur);
    id rgbName = ns_string_const("NSDeviceRGBColorSpace");
    id rgb = (color && rgbName) ? ((id (*)(id, SEL, id))objc_msgSend)(color, sel_registerName("colorUsingColorSpaceName:"), rgbName) : (id)0;
    if (!cg || !rgb) return;
    CGFloat cr, cgn, cb, ca;
    ((void (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
        rgb, sel_registerName("getRed:green:blue:alpha:"), &cr, &cgn, &cb, &ca);
    CGContextSaveGState(cg);
    CGContextSetRGBFillColor(cg, cr, cgn, cb, ca);
    CGContextFillRect(cg, CGRectMake(r.x, r.y, r.w, r.h));
    CGContextRestoreGState(cg);
}

/* ---- -[NSTextView drawViewBackgroundInRect:] ---- */
static IMP o_bg;
static void h_bg(id self, SEL _cmd, ds_rect r) {
    if (!ds_is_active() && ((signed char (*)(id, SEL))objc_msgSend)(self, sel_registerName("drawsBackground"))) {
        id bgc = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("backgroundColor"));
        if (ds_color_is_ours(bgc)) { id n = native_for(bgc, ROLE_BG); if (n) { fill_rect_with(n, r); return; } }
    }
    if (remapping() && view_remaps(self) &&
        ((signed char (*)(id, SEL))objc_msgSend)(self, sel_registerName("drawsBackground"))) {
        id bgc = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("backgroundColor"));
        ds_rgba d;
        if (display_rgba(bgc, ROLE_BG, &d)) {
            id cur = ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
            CGContextRef cg = cg_of(cur);
            if (cg) {
                CGContextSaveGState(cg);
                CGContextSetRGBFillColor(cg, d.r, d.g, d.b, d.a);
                CGContextFillRect(cg, CGRectMake(r.x, r.y, r.w, r.h));
                CGContextRestoreGState(cg);
                return;
            }
        }
    }
    ((void (*)(id, SEL, ds_rect))o_bg)(self, _cmd, r);
}

/* The fill colour AppKit actually set for these glyphs. That is NOT always the
   `attributes` foreground: selected text gets selectedTextColor (and other
   temporary attributes) applied at draw time. CGContextGetFillColorAsColor is
   exported by 10.9's CoreGraphics but undocumented, so look it up at runtime.
   Returns 0 when unavailable or the colour isn't grey/RGB. */
typedef CGColorRef (*get_fill_fn)(CGContextRef);
static int current_fill(CGContextRef cg, ds_rgba *out) {
    static get_fill_fn get_fill;
    static int looked;
    if (!looked) { get_fill = (get_fill_fn)dlsym(RTLD_DEFAULT, "CGContextGetFillColorAsColor"); looked = 1; }
    if (!get_fill) return 0;
    CGColorRef c = get_fill(cg);
    if (!c) return 0;
    const CGFloat *k = CGColorGetComponents(c);
    size_t n = CGColorGetNumberOfComponents(c);
    CGColorSpaceModel m = CGColorSpaceGetModel(CGColorGetColorSpace(c));
    if (m == kCGColorSpaceModelMonochrome && n == 2) { ds_rgba v = { k[0], k[0], k[0], k[1] }; *out = v; return 1; }
    if (m == kCGColorSpaceModelRGB && n == 4)        { ds_rgba v = { k[0], k[1], k[2], k[3] }; *out = v; return 1; }
    return 0;
}

/* ---- -[NSLayoutManager showCGGlyphs:positions:count:font:matrix:attributes:inContext:] ---- */
static IMP o_glyphs;
static void h_glyphs(id self, SEL _cmd, const CGGlyph *glyphs, const CGPoint *pos, unsigned long n,
                     id font, id matrix, id attrs, id ctx) {
    if (!ds_is_active()) {
        id key = ns_string_const("NSForegroundColorAttributeName");
        id fg = (attrs && key) ? ((id (*)(id, SEL, id))objc_msgSend)(attrs, sel_registerName("objectForKey:"), key) : (id)0;
        CGContextRef cg = cg_of(ctx);
        if (cg && ds_color_is_ours(fg)) {
            ds_rgba k = { 0, 0, 0, 1 };   /* native text colour */
            CGContextSetRGBFillColor(cg, k.r, k.g, k.b, k.a);
        }
    } else if (remapping() && view_remaps(first_text_view(self))) {
        CGContextRef cg = cg_of(ctx);
        ds_rgba cur, d;
        if (cg && current_fill(cg, &cur)) {
            if (!is_palette(cur, ROLE_FG)) {
                d = ds_adaptive_remap(cur);
                CGContextSetRGBFillColor(cg, d.r, d.g, d.b, d.a);
            }
        } else if (cg) {
            /* fallback: decide from the attributes foreground */
            id key = ns_string_const("NSForegroundColorAttributeName");
            id fg = (attrs && key) ? ((id (*)(id, SEL, id))objc_msgSend)(attrs, sel_registerName("objectForKey:"), key) : (id)0;
            if (display_rgba(fg ? fg : black_color(), ROLE_FG, &d))
                CGContextSetRGBFillColor(cg, d.r, d.g, d.b, d.a);
        }
    }
    ((void (*)(id, SEL, const CGGlyph *, const CGPoint *, unsigned long, id, id, id, id))o_glyphs)(
        self, _cmd, glyphs, pos, n, font, matrix, attrs, ctx);
}

/* ---- -[NSLayoutManager fillBackgroundRectArray:count:forCharacterRange:color:] ----
   The color argument is informational: AppKit has already set it as the current
   fill colour before calling, and the original fills with the current colour.
   So set the display colour as current, too. */
static IMP o_fill;
static void h_fill(id self, SEL _cmd, const ds_rect *rects, unsigned long n, ds_range cr, id color) {
    if (!ds_is_active() && ds_color_is_ours(color)) {
        id n = native_for(color, ROLE_BG);
        if (n) { ((void (*)(id, SEL))objc_msgSend)(n, sel_registerName("set")); color = n; }
    } else if (remapping() && view_remaps(first_text_view(self))) {
        id d = display_color(color, ROLE_BG);
        if (d != color) {
            ((void (*)(id, SEL))objc_msgSend)(d, sel_registerName("set"));
            color = d;
        }
    }
    ((void (*)(id, SEL, const ds_rect *, unsigned long, ds_range, id))o_fill)(self, _cmd, rects, n, cr, color);
}

/* ---- -[NSTextView drawInsertionPointInRect:color:turnedOn:] ---- */
static IMP o_caret;
static void h_caret(id self, SEL _cmd, ds_rect r, id color, signed char on) {
    if (!ds_is_active() && ds_color_is_ours(color)) color = native_for(color, ROLE_FG);
    else if (remapping() && view_remaps(self)) color = display_color(color, ROLE_FG);
    ((void (*)(id, SEL, ds_rect, id, signed char))o_caret)(self, _cmd, r, color, on);
}

static void swap(Method m, IMP imp, IMP *orig) {
    if (!m || *orig) return;
    *orig = method_getImplementation(m);
    method_setImplementation(m, imp);
}

void ds_textview_install(void) {
    static int installed = 0;
    if (installed) return;
    Class tv = objc_getClass("NSTextView"), lm = objc_getClass("NSLayoutManager"),
          col = objc_getClass("NSColor");
    if (!tv || !lm || !col) return;
    installed = 1;
    swap(class_getInstanceMethod(tv, sel_registerName("drawViewBackgroundInRect:")), (IMP)h_bg, &o_bg);
    swap(class_getInstanceMethod(tv, sel_registerName("drawInsertionPointInRect:color:turnedOn:")), (IMP)h_caret, &o_caret);
    swap(class_getInstanceMethod(lm, sel_registerName("showCGGlyphs:positions:count:font:matrix:attributes:inContext:")),
         (IMP)h_glyphs, &o_glyphs);
    swap(class_getInstanceMethod(lm, sel_registerName("fillBackgroundRectArray:count:forCharacterRange:color:")),
         (IMP)h_fill, &o_fill);
}
