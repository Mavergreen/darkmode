#include "ds_segment.h"
#include "ds_paint.h"      /* ds_is_active */
#include "ds_palette.h"
#include "ds_color.h"
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>

enum { BG_LIGHT = 0, BG_DARK = 1, BG_RAISED = 2, BG_LOWERED = 3 };   /* NSBackgroundStyle */

static IMP o_style;
static long h_style(id self, SEL _cmd, long segment) {
    long s = ((long (*)(id, SEL, long))o_style)(self, _cmd, segment);
    if (ds_is_active() && (s == BG_LIGHT || s == BG_RAISED)) return BG_DARK;
    return s;
}

/* A textured button's title (Calendar's "Calendars", Mail's) is drawn
   embossed in the dark: its cell's interior style is "raised". While
   active, the title alone is drawn as on a light style, in the light text
   colour. The cell answers "light" only inside its own title draw: the
   style an app's code sees elsewhere is left alone (answering "dark"
   everywhere crashed Mail, whose cell then asks a catalog colour for
   -whiteComponent). */
typedef struct { CGFloat x, y, w, h; } DSRect;
static IMP o_btn_style, o_btn_title;
static id g_titling;   /* the cell inside its title draw, main thread only */
static id g_imaging;   /* the cell inside its image draw, main thread only */
static long h_btn_style(id self, SEL _cmd) {
    long s = ((long (*)(id, SEL))o_btn_style)(self, _cmd);
    if (self == g_imaging && (s == BG_RAISED || s == BG_LIGHT)) return BG_DARK;
    return self == g_titling && s == BG_RAISED ? BG_LIGHT : s;
}

/* A button's template image (Font Book's and Keychain's +, Finder's gear)
   is drawn for its cell's style: "raised" or "light", a dark grey glyph
   embossed; on the dark faces we draw, barely there. Mojave draws them
   light (0.85), a disabled one dimmer (0.5). While active, the cell answers
   "dark" inside its own image draw, and AppKit draws the template white (a
   disabled one at its own lesser alpha); an image that is not a template
   ignores the style. As for titles, only inside the draw. */
static IMP o_btn_image;
static void h_btn_image(id self, SEL _cmd, id image, DSRect frame, id view) {
    typedef void (*fn)(id, SEL, id, DSRect, id);
    if (!ds_is_active() || g_imaging || !image) { ((fn)o_btn_image)(self, _cmd, image, frame, view); return; }
    g_imaging = self;
    ((fn)o_btn_image)(self, _cmd, image, frame, view);
    g_imaging = 0;
}
static int is_dark_colour(id c) {
    if (!c) return 1;
    id rgb = ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("colorUsingColorSpaceName:"),
                                                 (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!rgb) return 0;
    CGFloat r = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("redComponent")),
            g = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("greenComponent")),
            b = ((CGFloat (*)(id, SEL))objc_msgSend)(rgb, sel_registerName("blueComponent"));
    return (r + g + b) / 3 < 0.5 && (r > g ? r - g : g - r) < 0.1 && (g > b ? g - b : b - g) < 0.1;   /* a dark grey */
}
static DSRect h_btn_title(id self, SEL _cmd, id title, DSRect frame, id view) {
    typedef DSRect (*fn)(id, SEL, id, DSRect, id);
    if (!ds_is_active() || g_titling || !title
        || ((long (*)(id, SEL))o_btn_style)(self, sel_registerName("interiorBackgroundStyle")) != BG_RAISED)
        return ((fn)o_btn_title)(self, _cmd, title, frame, view);
    unsigned long len = ((unsigned long (*)(id, SEL))objc_msgSend)(title, sel_registerName("length"));
    id fg = len ? ((id (*)(id, SEL, id, unsigned long, void *))objc_msgSend)(title, sel_registerName("attribute:atIndex:effectiveRange:"),
                                                                            (id)CFSTR("NSColor"), 0, 0) : 0;
    id lit = title;
    if (len && is_dark_colour(fg)) {
        lit = ((id (*)(id, SEL))objc_msgSend)(title, sel_registerName("mutableCopy"));
        struct { unsigned long loc, len; } all = { 0, len };
        typedef struct { unsigned long loc, len; } R;
        ((void (*)(id, SEL, id, id, R))objc_msgSend)(lit, sel_registerName("addAttribute:value:range:"),
            (id)CFSTR("NSColor"), ds_color(ds_col_text()), *(R *)&all);
        ((void (*)(id, SEL, id, R))objc_msgSend)(lit, sel_registerName("removeAttribute:range:"), (id)CFSTR("NSShadow"), *(R *)&all);
    }
    g_titling = self;
    DSRect r = ((fn)o_btn_title)(self, _cmd, lit, frame, view);
    g_titling = 0;
    if (lit != title) ((void (*)(id, SEL))objc_msgSend)(lit, sel_registerName("release"));
    return r;
}

/* A textured pop-up's title (TextEdit's font pop-ups) is drawn by
   NSMenuItemCell, not -drawTitle:withFrame:inView:: the same "light inside
   the title draw" there. */
static IMP o_mi_title;
static void h_mi_title(id self, SEL _cmd, DSRect frame, id view) {
    if (!ds_is_active() || g_titling || !o_btn_style
        || ((long (*)(id, SEL))o_btn_style)(self, sel_registerName("interiorBackgroundStyle")) != BG_RAISED) {
        ((void (*)(id, SEL, DSRect, id))o_mi_title)(self, _cmd, frame, view);
        return;
    }
    g_titling = self;
    ((void (*)(id, SEL, DSRect, id))o_mi_title)(self, _cmd, frame, view);
    g_titling = 0;
}

/* A pop-up's image (Finder's arrange and action menus) is drawn by
   NSMenuItemCell's -drawImageWithFrame:inView:: the same "dark inside the
   image draw" there. */
static IMP o_mi_image;
static void h_mi_image(id self, SEL _cmd, DSRect frame, id view) {
    if (!ds_is_active() || g_imaging || !o_btn_style) {
        ((void (*)(id, SEL, DSRect, id))o_mi_image)(self, _cmd, frame, view);
        return;
    }
    g_imaging = self;
    ((void (*)(id, SEL, DSRect, id))o_mi_image)(self, _cmd, frame, view);
    g_imaging = 0;
}

void ds_segment_install(void) {
    Class mi = objc_getClass("NSMenuItemCell");
    Method mm = mi ? class_getInstanceMethod(mi, sel_registerName("drawTitleWithFrame:inView:")) : 0;
    if (mm && !o_mi_title && strcmp(method_getTypeEncoding(mm), "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48") == 0)
        o_mi_title = method_setImplementation(mm, (IMP)h_mi_title);
    Method mg2 = mi ? class_getInstanceMethod(mi, sel_registerName("drawImageWithFrame:inView:")) : 0;
    if (mg2 && !o_mi_image && strcmp(method_getTypeEncoding(mg2), "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48") == 0)
        o_mi_image = method_setImplementation(mg2, (IMP)h_mi_image);
    Class b = objc_getClass("NSButtonCell");
    Method ms = b ? class_getInstanceMethod(b, sel_registerName("interiorBackgroundStyle")) : 0,
           mt = b ? class_getInstanceMethod(b, sel_registerName("drawTitle:withFrame:inView:")) : 0,
           mg = b ? class_getInstanceMethod(b, sel_registerName("drawImage:withFrame:inView:")) : 0;
    if (ms && mt && !o_btn_style && strcmp(method_getTypeEncoding(ms), "q16@0:8") == 0) {
        o_btn_style = method_setImplementation(ms, (IMP)h_btn_style);
        o_btn_title = method_setImplementation(mt, (IMP)h_btn_title);
        if (mg && strcmp(method_getTypeEncoding(mg), "v64@0:8@16{CGRect={CGPoint=dd}{CGSize=dd}}24@56") == 0)
            o_btn_image = method_setImplementation(mg, (IMP)h_btn_image);
    }
    Class k = objc_getClass("NSSegmentedCell");
    SEL sel = sel_registerName("interiorBackgroundStyleForSegment:");
    Method m = k ? class_getInstanceMethod(k, sel) : 0;
    if (!m || o_style || strcmp(method_getTypeEncoding(m), "q24@0:8q16") != 0) return;
    o_style = method_getImplementation(m);
    if (!class_addMethod(k, sel, (IMP)h_style, "q24@0:8q16")) method_setImplementation(m, (IMP)h_style);
}
