#include "ds_appviews.h"
#include "ds_remap.h"
#include "ds_paint.h"      /* ds_is_active */
#include "ds_syscolor.h"   /* ds_syscolor_resolving */
#include "ds_fieldcell.h"  /* ds_fieldcell_on_literal_white */
#include "ds_layerbg.h"    /* ds_layerbg_inside */
#include "ds_occurrence.h" /* ds_occurrence_inside_darkened */
#include "ds_palette.h"    /* ds_col_control */
#include "ds_color.h"      /* ds_color */
#include "ds_params.h"     /* this app's rows */
#include "ds_role.h"       /* ds_role_color */
#include <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>
#include <stdlib.h>        /* free */
#include <dlfcn.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
#define DRAWRECT_ENC "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"

/* Views that paint a fixed light colour from their own getter: fix
   dm.appviews.fixed-getter.v1. The rows are this app's record's parameters
   ({class, getter, role}: proof/apps/<bundle-id>.json, via ds_params), up to
   DS_FIX_ROWS, each with its own trampolines below. */
/* eight of each trampoline: a row of this app's record uses the one of its index */
#define REP8(M) M(0) M(1) M(2) M(3) M(4) M(5) M(6) M(7)
#define IMPS8(p) { (IMP)p##0, (IMP)p##1, (IMP)p##2, (IMP)p##3, (IMP)p##4, (IMP)p##5, (IMP)p##6, (IMP)p##7 }
#define P(fix, i, key) ds_params_get(fix, i, key)
#define FIXED_GETTER "dm.appviews.fixed-getter.v1"
static struct { const char *cls, *getter, *role; IMP orig, orig_update, orig_draw; } g_rows[DS_FIX_ROWS];
static unsigned NROWS;
static void load_other_rows(void);
static void load_rows(void) {
    static int loaded;
    if (loaded) return;
    loaded = 1;
    ds_params_load();
    for (unsigned i = 0; i < ds_params_rows(FIXED_GETTER); i++) {
        const char *cls = ds_params_get(FIXED_GETTER, i, "class"), *getter = ds_params_get(FIXED_GETTER, i, "getter");
        if (!cls || !getter) continue;
        g_rows[NROWS].cls = cls; g_rows[NROWS].getter = getter;
        g_rows[NROWS].role = ds_params_get(FIXED_GETTER, i, "role");
        NROWS++;
    }
    load_other_rows();
}

/* While active, a light colour comes back dark (lightness inverted, hue
   kept); a dark one, a pattern, or nil comes back as it was. Read in the
   colour's own (calibrated) terms and given back in device RGB, as
   ds_layerbg does for layers and as the palette is: given back calibrated
   it shows lighter, and a label shows a box on the layer it should match.
   (Text lightened stays calibrated: brighter on screen, as text should be.) */
static id darken_as(id color, const char *role);
static id darken(id color) { return darken_as(color, "adaptive"); }
/* role: proof/CONTRACT.md's; an unknown or missing one is adaptive */
static id darken_as(id color, const char *role) {
    if (!color || !ds_is_active()) return color;
    id rgb = MSG(id, id, SEL, id)(color, sel_registerName("colorUsingColorSpaceName:"),
                                  (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!rgb) return color;
    ds_rgba in = {
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("redComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("greenComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("blueComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("alphaComponent")) };
    if ((in.r + in.g + in.b) / 3 < 0.5) return color;
    ds_rgba o;
    if (!ds_role_color(role, in, &o)) o = ds_adaptive_remap(in);
    return MSG(id, Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat)(objc_getClass("NSColor"),
        sel_registerName("colorWithDeviceRed:green:blue:alpha:"), o.r, o.g, o.b, o.a);
}

/* Inactive, a colour of ours the view stored while dark (Finder's list
   header row copies its outline view's -backgroundColor, ds_listbg's, when
   it is made) reads as the native colour it stands for; one we do not
   know comes back as it was. */
static id stored_native(id color) {
    if (!color || ds_is_active() || !ds_color_is_ours(color)) return color;
    const char *name = color == ds_color(ds_col_field()) ? "controlBackgroundColor"
                     : color == ds_color(ds_col_window()) ? "windowBackgroundColor"
                     : color == ds_color(ds_col_control()) ? "secondarySelectedControlColor" : 0;
    return name ? MSG(id, Class, SEL)(objc_getClass("NSColor"), sel_registerName(name)) : color;
}

/* One trampoline per row, so each knows its original IMP. */
#define ROW_IMP(i) static id imp_##i(id self, SEL _cmd) { \
    return darken_as(stored_native(((id (*)(id, SEL))g_rows[i].orig)(self, _cmd)), g_rows[i].role); }
ROW_IMP(0) ROW_IMP(1) ROW_IMP(2) ROW_IMP(3) ROW_IMP(4) ROW_IMP(5) ROW_IMP(6) ROW_IMP(7)
static const IMP g_imps[] = { (IMP)imp_0, (IMP)imp_1, (IMP)imp_2, (IMP)imp_3, (IMP)imp_4, (IMP)imp_5, (IMP)imp_6, (IMP)imp_7 };

/* A layer-backed view may paint its layer in -updateLayer straight from its
   ivar. Afterwards, while active, paint the layer from the (darkened) getter. */
#define ROW_UPDATE(i) static void upd_##i(id self, SEL _cmd) { \
    ((void (*)(id, SEL))g_rows[i].orig_update)(self, _cmd); \
    if (ds_is_active()) paint_layer(self, i); }
static void paint_layer(id self, unsigned i) {
    id layer = MSG(id, id, SEL)(self, sel_registerName("layer"));
    id c = layer ? MSG(id, id, SEL)(self, sel_registerName(g_rows[i].getter)) : (id)0;
    if (c) MSG(void, id, SEL, void *)(layer, sel_registerName("setBackgroundColor:"),
                                      MSG(void *, id, SEL)(c, sel_registerName("CGColor")));
}
ROW_UPDATE(0) ROW_UPDATE(1) ROW_UPDATE(2) ROW_UPDATE(3) ROW_UPDATE(4) ROW_UPDATE(5) ROW_UPDATE(6) ROW_UPDATE(7)
static const IMP g_updates[] = { (IMP)upd_0, (IMP)upd_1, (IMP)upd_2, (IMP)upd_3, (IMP)upd_4, (IMP)upd_5, (IMP)upd_6, (IMP)upd_7 };

/* Outside a layer the view fills itself in -drawRect:, also from its ivar.
   While active, fill the dirty rect with the (darkened) getter instead. */
typedef struct { CGFloat x, y, w, h; } DSRect;   /* NSRect by value */
typedef void (*NSRectFill_fn)(DSRect);   /* AppKit's NSRectFill, looked up: no AppKit link */
#define ROW_DRAW(i) static void drw_##i(id self, SEL _cmd, DSRect r) { \
    if (!ds_is_active()) { ((void (*)(id, SEL, DSRect))g_rows[i].orig_draw)(self, _cmd, r); return; } \
    fill(self, i, r); }
static void fill(id self, unsigned i, DSRect r) {
    SEL dbg = sel_registerName("drawsBackground");   /* Font Book's: a view may draw none */
    if (MSG(char, id, SEL, SEL)(self, sel_registerName("respondsToSelector:"), dbg) && !MSG(char, id, SEL)(self, dbg)) return;
    id c = MSG(id, id, SEL)(self, sel_registerName(g_rows[i].getter));
    if (!c) return;
    MSG(void, id, SEL)(c, sel_registerName("set"));
    NSRectFill_fn f = (NSRectFill_fn)dlsym(RTLD_DEFAULT, "NSRectFill");
    if (f) f(r);
}
ROW_DRAW(0) ROW_DRAW(1) ROW_DRAW(2) ROW_DRAW(3) ROW_DRAW(4) ROW_DRAW(5) ROW_DRAW(6) ROW_DRAW(7)
static const IMP g_draws[] = { (IMP)drw_0, (IMP)drw_1, (IMP)drw_2, (IMP)drw_3, (IMP)drw_4, (IMP)drw_5, (IMP)drw_6, (IMP)drw_7 };
typedef char row_tables_match[(sizeof g_imps / sizeof g_imps[0]) == DS_FIX_ROWS &&
                              (sizeof g_updates / sizeof g_updates[0]) == DS_FIX_ROWS &&
                              (sizeof g_draws / sizeof g_draws[0]) == DS_FIX_ROWS ? 1 : -1];

/* Views that render their text into a cached image, on their own opaque
   background (for font smoothing), from a text colour getter and a
   background getter: Calendar's month day numbers. While active the
   background comes back as the view's own layer colour (which ds_layerbg
   has darkened; the getter's darkened if it has none), and a
   dark text colour lightened; a switch remakes the image with the view's
   own -<refresh>NO, which keys its cache on those colours. */
#define IMAGED_FIX "dm.appviews.imaged-text.v1"   /* rows {class, bg, text, refresh, role} */
static struct { const char *cls, *bg, *text, *refresh, *role; IMP orig_bg, orig_text; } g_imaged[DS_FIX_ROWS];
static unsigned NIMAGED;
static id lighten(id color) {   /* a dark colour, lightness inverted, hue kept */
    if (!color || !ds_is_active()) return color;
    id rgb = MSG(id, id, SEL, id)(color, sel_registerName("colorUsingColorSpaceName:"),
                                  (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!rgb) return color;
    ds_rgba in = {
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("redComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("greenComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("blueComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("alphaComponent")) };
    if ((in.r + in.g + in.b) / 3 >= 0.5) return color;
    ds_rgba o = ds_adaptive_remap(in);
    return MSG(id, Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat)(objc_getClass("NSColor"),
        sel_registerName("colorWithCalibratedRed:green:blue:alpha:"), o.r, o.g, o.b, o.a);
}
/* Cells that answer a fixed dark text colour from their own getter, drawn
   on a surface we darkened: fix dm.appviews.dark-text.v1, rows {class,
   getter} (proof/apps/<bundle-id>.json). Activity Monitor's ImageTextCell
   overrides -textColor, so the general hook on -[NSTextFieldCell textColor]
   (imp_cell_text) never runs for it; a pane's labels with a nib's literal
   black on the window are outside that hook's places (a table row, a listed
   view, a field's own white). While drawing to the screen dark
   (ds_syscolor_resolving), a dark colour from the getter comes back
   lightened (lightness inverted, hue kept: red stays red); the stored
   colour never changes. */
#define DARKTEXT_FIX "dm.appviews.dark-text.v1"   /* rows {class, getter} */
static struct { const char *cls, *getter; IMP orig; } g_darktext[DS_FIX_ROWS];
static unsigned NDARKTEXT;
#define DARKTEXT(i) static id darktext_##i(id self, SEL _cmd) { \
    id c = ((id (*)(id, SEL))g_darktext[i].orig)(self, _cmd); \
    return ds_syscolor_resolving() ? lighten(c) : c; }
/* the image sits on the view's layer: while active, its background is that
   layer's (dark) colour exactly, else the getter's darkened */
static id layer_or_darken(id self, id color, const char *role) {
    if (!color || !ds_is_active()) return color;
    id layer = MSG(id, id, SEL)(self, sel_registerName("layer"));
    void *cg = layer ? MSG(void *, id, SEL)(layer, sel_registerName("backgroundColor")) : 0;
    id lc = cg ? MSG(id, Class, SEL, void *)(objc_getClass("NSColor"), sel_registerName("colorWithCGColor:"), cg) : (id)0;
    return lc ? lc : darken_as(color, role);
}
#define IMG_IMP(i) \
    static id img_bg_##i(id self, SEL _cmd) { return layer_or_darken(self, ((id (*)(id, SEL))g_imaged[i].orig_bg)(self, _cmd), g_imaged[i].role); } \
    static id img_text_##i(id self, SEL _cmd) { return lighten(((id (*)(id, SEL))g_imaged[i].orig_text)(self, _cmd)); }
REP8(IMG_IMP)
static const IMP g_img_bgs[] = IMPS8(img_bg_), g_img_texts[] = IMPS8(img_text_);
REP8(DARKTEXT)
static const IMP g_darktext_imps[] = IMPS8(darktext_);
static IMP swap_getter(Class c, const char *name, IMP mine) {
    Method m = class_getInstanceMethod(c, sel_registerName(name));
    if (!m || strcmp(method_getTypeEncoding(m), "@16@0:8") != 0) return 0;
    IMP orig = method_getImplementation(m);
    if (!class_addMethod(c, method_getName(m), mine, "@16@0:8")) method_setImplementation(m, mine);
    return orig;
}
static void install_darktext(void) {
    for (unsigned i = 0; i < NDARKTEXT; i++) {
        if (g_darktext[i].orig) continue;
        Class c = objc_getClass(g_darktext[i].cls);
        if (c) g_darktext[i].orig = swap_getter(c, g_darktext[i].getter, g_darktext_imps[i]);
    }
}
static void install_imaged(void) {
    for (unsigned i = 0; i < NIMAGED; i++) {
        if (g_imaged[i].orig_bg) continue;
        Class c = objc_getClass(g_imaged[i].cls);
        Method r = c ? class_getInstanceMethod(c, sel_registerName(g_imaged[i].refresh)) : 0;
        char *arg = r ? method_copyArgumentType(r, 2) : 0;
        int takes_bool = arg && (strcmp(arg, "c") == 0 || strcmp(arg, "B") == 0);
        free(arg);
        if (!takes_bool || !class_getInstanceMethod(c, sel_registerName(g_imaged[i].text))) continue;
        IMP bg = swap_getter(c, g_imaged[i].bg, g_img_bgs[i]);
        if (!bg) continue;
        g_imaged[i].orig_text = swap_getter(c, g_imaged[i].text, g_img_texts[i]);
        g_imaged[i].orig_bg = bg;
    }
}

/* Views whose -drawRect: fills with a literal +[NSColor whiteColor]
   (Keychain Access's item summary, Activity Monitor's box). While one of them draws and dark is on,
   +whiteColor answers the darkened white; everywhere else it is untouched. */
/* Table row views that draw their own selection in a literal light colour
   (Contacts' person list: a pale blue, 0.96/0.97/1.00, from AddressBook's
   +[ABColor lightRowAlternateSelectionColor]): fix dm.appviews.selection.v1,
   rows {class}. While active, the row fills its selection with the palette's
   own: the selection blue when emphasized (its table has focus), the
   control grey when not, as a plain table's selection resolves dark
   (ds_syscolor). Its own highlight style is AddressBook's (2), which
   NSTableRowView's drawing doesn't draw dark, so the row paints it itself. */
#define SELECTION_FIX "dm.appviews.selection.v1"   /* rows {class} */
static struct { const char *cls; IMP orig; } g_selection[DS_FIX_ROWS];
static unsigned NSELECTION;
static void fill_selection(id row, DSRect r) {
    id gc = MSG(id, Class, SEL)(objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
    CGContextRef cg = gc ? (CGContextRef)MSG(void *, id, SEL)(gc, sel_registerName("graphicsPort")) : 0;
    if (!cg) return;
    ds_rgba c = MSG(signed char, id, SEL)(row, sel_registerName("isEmphasized")) ? ds_col_selection() : ds_col_control();
    CGContextSaveGState(cg);
    CGContextSetRGBFillColor(cg, c.r, c.g, c.b, 1);
    CGContextFillRect(cg, CGRectMake(r.x, r.y, r.w, r.h));
    CGContextRestoreGState(cg);
}
#define SEL_DRAW(i) static void seldraw_##i(id self, SEL _cmd, DSRect r) { \
    if (ds_is_active()) fill_selection(self, r); \
    else ((void (*)(id, SEL, DSRect))g_selection[i].orig)(self, _cmd, r); }
REP8(SEL_DRAW)
static const IMP g_seldraws[] = IMPS8(seldraw_);
/* ... and, selected while active, it is a dark background to its cells
   (NSBackgroundStyleDark): they draw their text light on it, as on a
   native dark selection, not the dark text they chose for the pale one */
static IMP g_sel_style[DS_FIX_ROWS];
#define SEL_STYLE(i) static long selstyle_##i(id self, SEL _cmd) { \
    if (ds_is_active() && MSG(signed char, id, SEL)(self, sel_registerName("isSelected"))) return 1; \
    return ((long (*)(id, SEL))g_sel_style[i])(self, _cmd); }
REP8(SEL_STYLE)
static const IMP g_selstyles[] = IMPS8(selstyle_);
static void install_selection(void) {
    for (unsigned i = 0; i < NSELECTION; i++) {
        if (g_selection[i].orig) continue;
        Class c = objc_getClass(g_selection[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName("drawSelectionInRect:")) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), DRAWRECT_ENC) != 0) continue;
        g_selection[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), g_seldraws[i], DRAWRECT_ENC))
            method_setImplementation(m, g_seldraws[i]);
        Method st = class_getInstanceMethod(c, sel_registerName("interiorBackgroundStyle"));
        if (st && strcmp(method_getTypeEncoding(st), "q16@0:8") == 0) {
            g_sel_style[i] = method_getImplementation(st);
            if (!class_addMethod(c, method_getName(st), g_selstyles[i], "q16@0:8"))
                method_setImplementation(st, g_selstyles[i]);
        }
    }
}

/* Views that cache an image of what they show for the mode they made it in,
   and remake it on a message of their own (Contacts' ABFadingImageView, the
   fade at the foot of a card: -updateMaskingImage draws its superviews into
   it, so a card launched dark kept a dark fade after a switch to light):
   fix dm.appviews.switch-refresh.v1, rows {class, selector}. Every switch
   sends each view of a listed class its selector (no arguments; one it does
   not answer is skipped), then redraws it. */
#define REFRESH_FIX "dm.appviews.switch-refresh.v1"   /* rows {class, selector} */
static struct { const char *cls, *sel; } g_refresh[DS_FIX_ROWS];
static unsigned NREFRESH;

#define LITERAL_FIX "dm.appviews.literal-draw.v1"   /* rows {class, role} */
static struct { const char *cls, *role; IMP orig; } g_literal[DS_FIX_ROWS];
static unsigned NLITERAL;
static int g_in_literal;   /* main thread only, as drawing is */
static int g_darkening;    /* inside darken_as for a literal (dm.appviews.literal-fill.v2) */
static const char *g_literal_role;   /* the drawing row's */
#define LIT_DRAW(i) static void lit_##i(id self, SEL _cmd, DSRect r) { \
    const char *was = g_literal_role; g_literal_role = g_literal[i].role; \
    g_in_literal++; ((void (*)(id, SEL, DSRect))g_literal[i].orig)(self, _cmd, r); g_in_literal--; \
    g_literal_role = was; }
REP8(LIT_DRAW)
static const IMP g_lit_draws[] = IMPS8(lit_);

static IMP g_white;
static id imp_white(id self, SEL _cmd) {
    id c = ((id (*)(id, SEL))g_white)(self, _cmd);
    if (!g_in_literal) return c;
    g_darkening++;   /* its colour-space read may meet a hooked constructor */
    id o = darken_as(c, g_literal_role);
    g_darkening--;
    return o;
}

/* A view that fills its surfaces from literal colours made by NSColor's
   component constructors: Dictionary's index sidebar (DSIndexTableView's
   -drawBackgroundInClipRect:, an sRGB 0.97 and a gradient, in a method
   of its own beside the rows it draws), Automator's workflow canvas
   (AMWorkflowView's -drawRect:, device white 0.95, and a 0.7 pill under
   its +whiteColor message): fix dm.appviews.literal-fill.v2, rows
   {class, selector, role}. While the listed method runs (its type a
   drawRect:'s), a light colour from a component constructor comes back
   dark, as the row's role says. +whiteColor is left alone (v1 darkened
   it too): there it is the text on those surfaces. Only that method:
   a table's rows (its selection's white text) draw as before. */
#define FILL_FIX "dm.appviews.literal-fill.v2"   /* rows {class, selector, role} */
static struct { const char *cls, *sel, *role; IMP orig; } g_fill[DS_FIX_ROWS];
static unsigned NFILL;
static int g_in_fill;   /* main thread only, as drawing is */
#define FILL_DRAW(i) static void fill_##i(id self, SEL _cmd, DSRect r) { \
    const char *was = g_literal_role; g_literal_role = g_fill[i].role; \
    g_in_fill++; ((void (*)(id, SEL, DSRect))g_fill[i].orig)(self, _cmd, r); \
    g_in_fill--; g_literal_role = was; }
REP8(FILL_DRAW)
static const IMP g_fill_draws[] = IMPS8(fill_);
typedef char fill_tables_match[(sizeof g_fill_draws / sizeof g_fill_draws[0]) == DS_FIX_ROWS ? 1 : -1];

/* the component constructors, each IMP kept by its selector's name. Only a
   call from outside AppKit, the app's own drawing code (ra: the caller,
   objc_msgSend having tail-called us): AppKit makes colours with these
   itself, +whiteColor from +colorWithCalibratedWhite:alpha: (the text on
   those surfaces) and -colorUsingColorSpaceName: as darken_as reads a
   colour (darkened there, the fill would read as dark and come back
   light). Nor while darkening, whoever calls. */
static const void *g_appkit_base;   /* AppKit's image, from a constructor's own IMP */
static id fill_darken(id c, const void *ra) {
    if (!g_in_fill || g_darkening) return c;
    Dl_info in;
    if (g_appkit_base && dladdr(ra, &in) && in.dli_fbase == g_appkit_base) return c;
    g_darkening++;
    id o = darken_as(c, g_literal_role);
    g_darkening--;
    return o;
}
static IMP g_rgba_orig[4], g_wa_orig[2];
static const char *const g_rgba_sels[4] = { "colorWithSRGBRed:green:blue:alpha:",
    "colorWithCalibratedRed:green:blue:alpha:", "colorWithDeviceRed:green:blue:alpha:",
    "colorWithRed:green:blue:alpha:" };
static const char *const g_wa_sels[2] = { "colorWithCalibratedWhite:alpha:", "colorWithDeviceWhite:alpha:" };
#define RGBA_CTOR(i) static id rgba_##i(id self, SEL _cmd, CGFloat r, CGFloat g, CGFloat b, CGFloat a) { \
    id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))g_rgba_orig[i])(self, _cmd, r, g, b, a); \
    return fill_darken(c, __builtin_return_address(0)); }
RGBA_CTOR(0) RGBA_CTOR(1) RGBA_CTOR(2) RGBA_CTOR(3)
static const IMP g_rgba_imps[4] = { (IMP)rgba_0, (IMP)rgba_1, (IMP)rgba_2, (IMP)rgba_3 };
#define WA_CTOR(i) static id wa_##i(id self, SEL _cmd, CGFloat w, CGFloat a) { \
    id c = ((id (*)(id, SEL, CGFloat, CGFloat))g_wa_orig[i])(self, _cmd, w, a); \
    return fill_darken(c, __builtin_return_address(0)); }
WA_CTOR(0) WA_CTOR(1)
static const IMP g_wa_imps[2] = { (IMP)wa_0, (IMP)wa_1 };
static void install_ctors(void) {
    Class meta = object_getClass((id)objc_getClass("NSColor"));
    for (unsigned i = 0; meta && i < 4; i++) {
        Method m = g_rgba_orig[i] ? 0 : class_getInstanceMethod(meta, sel_registerName(g_rgba_sels[i]));
        if (m && strcmp(method_getTypeEncoding(m), "@48@0:8d16d24d32d40") == 0)
            g_rgba_orig[i] = method_setImplementation(m, g_rgba_imps[i]);
    }
    for (unsigned i = 0; meta && i < 2; i++) {
        Method m = g_wa_orig[i] ? 0 : class_getInstanceMethod(meta, sel_registerName(g_wa_sels[i]));
        if (m && strcmp(method_getTypeEncoding(m), "@32@0:8d16d24") == 0)
            g_wa_orig[i] = method_setImplementation(m, g_wa_imps[i]);
    }
    IMP own = g_rgba_orig[0] ? g_rgba_orig[0] : g_wa_orig[0];
    Dl_info a;
    if (!g_appkit_base && own && dladdr((const void *)own, &a)) g_appkit_base = a.dli_fbase;
}

/* Views (or a theme object) that do paint from their own colour or gradient
   getters, among other things (Xcode's DVTBorderedView: its background,
   then its highlight and borders; IDEButtonWithBackgroundColor: its fill,
   then its title): fix dm.appviews.painted-getter.v1, rows {class, getter,
   role}. While active a light colour comes back dark, a gradient with its
   light stops dark; the drawing is the app's own, where fixed-getter fills
   the whole view in its place. An attributed string (the library's
   DVTLibraryAssetView: its -text, black on that background) comes back with
   its dark runs light, one with no colour too. getter: one name, or several of the class's
   with spaces between (at most PGETS in all). A dark one remembers what it stands for: one
   the app stored while dark reads as the native one once inactive. */
#define PGET_FIX "dm.appviews.painted-getter.v1"   /* rows {class, getter, role} */
#define PGETS 16
static struct { const char *cls, *role; char getter[64]; IMP orig; } g_pget[PGETS];
static unsigned NPGET;
static char k_pget_src, k_pget_dark;   /* on ours: the native one; on a gradient: its dark copy */
static id dark_gradient(id g, const char *role) {
    id d = objc_getAssociatedObject(g, &k_pget_dark);
    if (d) return d;
    long n = MSG(long, id, SEL)(g, sel_registerName("numberOfColorStops"));
    if (n < 2 || n > 16) return g;
    id colors = MSG(id, Class, SEL)(objc_getClass("NSMutableArray"), sel_registerName("array"));
    CGFloat at[16];
    for (long i = 0; i < n; i++) {
        id c = 0;
        MSG(void, id, SEL, id *, CGFloat *, long)(g, sel_registerName("getColor:location:atIndex:"), &c, &at[i], i);
        if (!c) return g;
        MSG(void, id, SEL, id)(colors, sel_registerName("addObject:"), darken_as(c, role));
    }
    d = MSG(id, id, SEL)((id)objc_getClass("NSGradient"), sel_registerName("alloc"));
    d = MSG(id, id, SEL, id, const CGFloat *, id)(d, sel_registerName("initWithColors:atLocations:colorSpace:"),
            colors, at, MSG(id, id, SEL)(g, sel_registerName("colorSpace")));
    if (!d) return g;
    /* the light one keeps the dark; not the other way round, a cycle */
    objc_setAssociatedObject(g, &k_pget_dark, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MSG(void, id, SEL)(d, sel_registerName("release"));
    return d;
}
static id lighten_attr(id as, id dflt);
static id painted(id c, const char *role) {
    if (!c) return c;
    if (!ds_is_active()) { id src = objc_getAssociatedObject(c, &k_pget_src); return src ? src : c; }
    Class at = objc_getClass("NSAttributedString");
    if (at && MSG(char, id, SEL, Class)(c, sel_registerName("isKindOfClass:"), at))
        return lighten_attr(c, MSG(id, Class, SEL)(objc_getClass("NSColor"), sel_registerName("blackColor")));
    Class gr = objc_getClass("NSGradient");
    if (gr && MSG(char, id, SEL, Class)(c, sel_registerName("isKindOfClass:"), gr)) return dark_gradient(c, role);
    id d = darken_as(c, role);
    if (d != c) objc_setAssociatedObject(d, &k_pget_src, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return d;
}
#define PGET(i) static id pget_##i(id self, SEL _cmd) { \
    return painted(((id (*)(id, SEL))g_pget[i].orig)(self, _cmd), g_pget[i].role); }
REP8(PGET) PGET(8) PGET(9) PGET(10) PGET(11) PGET(12) PGET(13) PGET(14) PGET(15)
static const IMP g_pgets[PGETS] = { (IMP)pget_0, (IMP)pget_1, (IMP)pget_2, (IMP)pget_3, (IMP)pget_4, (IMP)pget_5, (IMP)pget_6, (IMP)pget_7,
    (IMP)pget_8, (IMP)pget_9, (IMP)pget_10, (IMP)pget_11, (IMP)pget_12, (IMP)pget_13, (IMP)pget_14, (IMP)pget_15 };
static void install_pget(void) {
    for (unsigned i = 0; i < NPGET; i++) {
        if (g_pget[i].orig) continue;
        Class c = objc_getClass(g_pget[i].cls);
        Method m = c ? class_getInstanceMethod(c, sel_registerName(g_pget[i].getter)) : 0;
        if (!m || strcmp(method_getTypeEncoding(m), "@16@0:8") != 0) continue;
        g_pget[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), g_pgets[i], "@16@0:8")) method_setImplementation(m, g_pgets[i]);
    }
}

/* Text drawn on a white we darkened: apps that paint their own white also
   hard-code black text on it (Contacts' card values, Keychain Access's
   fields with a nib's literal white), and so do table cells (Finder's list
   names) on the rows we darken. -[NSTextFieldCell textColor], asked while
   drawing to screen for a cell whose control sits inside a listed view or a
   table row, or that fills its own literal white, inverts a dark colour's lightness (hue kept, so a
   link stays blue). The stored colour never changes. */
static int inside_listed(id view) {
    for (id v = view; v; v = MSG(id, id, SEL)(v, sel_registerName("superview"))) {
        for (unsigned i = 0; i < NROWS; i++) {
            Class c = g_rows[i].orig ? objc_getClass(g_rows[i].cls) : 0;
            if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)) return 1;
        }
        for (unsigned i = 0; i < NPGET; i++) {
            Class c = g_pget[i].orig ? objc_getClass(g_pget[i].cls) : 0;
            if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)) return 1;
        }
    }
    return 0;
}
/* A view-based table row: its background is dark while active (ds_listbg),
   so its cells' literal dark text (Finder's list names) is dark on dark.
   So is a cell-based table's (Activity Monitor's process list): there the
   cell's control view is the table itself. */
static int inside_table_row(id view) {
    Class row = objc_getClass("NSTableRowView"), table = objc_getClass("NSTableView");
    if (view && table && MSG(char, id, SEL, Class)(view, sel_registerName("isKindOfClass:"), table)) return 1;
    for (id v = view; v && row; v = MSG(id, id, SEL)(v, sel_registerName("superview")))
        if (MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), row)) return 1;
    return 0;
}
static IMP g_cell_text;
static id imp_cell_text(id self, SEL _cmd) {
    id c = ((id (*)(id, SEL))g_cell_text)(self, _cmd);
    if (!c || !ds_syscolor_resolving()) return c;
    id cv = MSG(id, id, SEL)(self, sel_registerName("controlView"));
    if (!ds_fieldcell_on_literal_white(self) && !inside_listed(cv) && !inside_table_row(cv)) return c;
    id rgb = MSG(id, id, SEL, id)(c, sel_registerName("colorUsingColorSpaceName:"),
                                  (id)CFSTR("NSCalibratedRGBColorSpace"));
    if (!rgb) return c;
    ds_rgba in = {
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("redComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("greenComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("blueComponent")),
        MSG(CGFloat, id, SEL)(rgb, sel_registerName("alphaComponent")) };
    if ((in.r + in.g + in.b) / 3 >= 0.5) return c;
    ds_rgba o = ds_adaptive_remap(in);
    return MSG(id, Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat)(objc_getClass("NSColor"),
        sel_registerName("colorWithCalibratedRed:green:blue:alpha:"), o.r, o.g, o.b, o.a);
}

/* A layer-backed text field's attributed string, as its cell draws it into
   the NSTextLayer while active (ds_syscolor_in_textlayer), inside a surface
   ds_layerbg darkens (Calendar's CalUI views): a literal dark foreground
   (Calendar's week headers) comes back light, lightness inverted, hue kept.
   Elsewhere a field may sit on the app's own light pane (Messages' sign-in),
   left alone. A copy: the stored string never changes. */
/* a copy of an attributed string with its dark foreground runs lightened
   (lightness inverted, hue kept), or the string itself if it has none. A
   run with no colour draws in dflt, if given (a cell's has its textColor). */
static id lighten_attr(id as, id dflt) {
    id key = (id)CFSTR("NSColor");   /* NSForegroundColorAttributeName */
    unsigned long len = MSG(unsigned long, id, SEL)(as, sel_registerName("length"));
    id copy = 0;
    typedef struct { unsigned long loc, len; } NSRange_;
    for (unsigned long i = 0; i < len; ) {
        NSRange_ r = { i, 1 };
        id c = MSG(id, id, SEL, id, unsigned long, NSRange_ *)(as,
                   sel_registerName("attribute:atIndex:effectiveRange:"), key, i, &r);
        if (r.len == 0) r.len = 1;
        id l = c ? lighten(c) : dflt ? lighten(dflt) : (id)0;
        if (l && l != c && l != dflt) {
            if (!copy) copy = MSG(id, id, SEL)(MSG(id, id, SEL)(as, sel_registerName("mutableCopy")), sel_registerName("autorelease"));
            MSG(void, id, SEL, id, id, NSRange_)(copy, sel_registerName("addAttribute:value:range:"), key, l, r);
        }
        i = r.loc + r.len > i ? r.loc + r.len : i + 1;
    }
    /* and a light shadow turns dark: under dark text on a light pane it is
       the engraving (Messages' sign-in, white 1 point below), under the text
       lightened a halo. Darkened, not dropped: a text field with no shadow
       draws its text smoothed against its background through another path,
       one that ignores this string (Messages' "Not Now" came out dark). */
    id skey = (id)CFSTR("NSShadow");   /* NSShadowAttributeName */
    for (unsigned long i = 0; i < len; ) {
        NSRange_ r = { i, 1 };
        id sh = MSG(id, id, SEL, id, unsigned long, NSRange_ *)(as,
                    sel_registerName("attribute:atIndex:effectiveRange:"), skey, i, &r);
        if (r.len == 0) r.len = 1;
        id sc = sh ? MSG(id, id, SEL)(sh, sel_registerName("shadowColor")) : (id)0;
        id rgb = sc ? MSG(id, id, SEL, id)(sc, sel_registerName("colorUsingColorSpaceName:"), (id)CFSTR("NSCalibratedRGBColorSpace")) : (id)0;
        if (rgb && (MSG(CGFloat, id, SEL)(rgb, sel_registerName("redComponent")) + MSG(CGFloat, id, SEL)(rgb, sel_registerName("greenComponent"))
                    + MSG(CGFloat, id, SEL)(rgb, sel_registerName("blueComponent"))) / 3 > 0.5) {
            if (!copy) copy = MSG(id, id, SEL)(MSG(id, id, SEL)(as, sel_registerName("mutableCopy")), sel_registerName("autorelease"));
            id dsh = MSG(id, id, SEL)(MSG(id, id, SEL)(sh, sel_registerName("copy")), sel_registerName("autorelease"));
            id black = MSG(id, Class, SEL, CGFloat, CGFloat)(objc_getClass("NSColor"), sel_registerName("colorWithCalibratedWhite:alpha:"),
                                                            0, MSG(CGFloat, id, SEL)(rgb, sel_registerName("alphaComponent")));
            MSG(void, id, SEL, id)(dsh, sel_registerName("setShadowColor:"), black);
            MSG(void, id, SEL, id, id, NSRange_)(copy, sel_registerName("addAttribute:value:range:"), skey, dsh, r);
        }
        i = r.loc + r.len > i ? r.loc + r.len : i + 1;
    }
    return copy ? copy : as;
}

/* Text in a selected row of a listed selection class (dm.appviews.selection.v1),
   while drawing dark: its runs that are dark or a muted mid tone (Contacts'
   selected name, 0.45 grey-blue, chosen for its pale selection) draw in the
   palette's light text, as native draws white on a dark selection. A copy:
   the stored string never changes. */
static int in_selected_row(id view) {
    for (id v = view; v; v = MSG(id, id, SEL)(v, sel_registerName("superview")))
        for (unsigned i = 0; i < NSELECTION; i++) {
            Class c = g_selection[i].orig ? objc_getClass(g_selection[i].cls) : 0;
            if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
                return MSG(signed char, id, SEL)(v, sel_registerName("isSelected")) != 0;
        }
    return 0;
}
static id whiten_attr(id as) {
    id key = (id)CFSTR("NSColor");   /* NSForegroundColorAttributeName */
    id light = ds_color(ds_col_text());
    unsigned long len = MSG(unsigned long, id, SEL)(as, sel_registerName("length"));
    id copy = 0;
    typedef struct { unsigned long loc, len; } NSRange_;
    for (unsigned long i = 0; i < len; ) {
        NSRange_ r = { i, 1 };
        id c = MSG(id, id, SEL, id, unsigned long, NSRange_ *)(as,
                   sel_registerName("attribute:atIndex:effectiveRange:"), key, i, &r);
        if (r.len == 0) r.len = 1;
        id rgb = c ? MSG(id, id, SEL, id)(c, sel_registerName("colorUsingColorSpaceName:"), (id)CFSTR("NSCalibratedRGBColorSpace")) : (id)0;
        CGFloat l = rgb ? (MSG(CGFloat, id, SEL)(rgb, sel_registerName("redComponent")) + MSG(CGFloat, id, SEL)(rgb, sel_registerName("greenComponent"))
                           + MSG(CGFloat, id, SEL)(rgb, sel_registerName("blueComponent"))) / 3 : 0;
        if (!c || l < 0.7) {
            if (!copy) copy = MSG(id, id, SEL)(MSG(id, id, SEL)(as, sel_registerName("mutableCopy")), sel_registerName("autorelease"));
            MSG(void, id, SEL, id, id, NSRange_)(copy, sel_registerName("addAttribute:value:range:"), key, light, r);
        }
        i = r.loc + r.len > i ? r.loc + r.len : i + 1;
    }
    return copy ? copy : as;
}

/* inside a surface ds_layerbg darkens, or on Messages' pane, its own
   picture darkened (ds_occurrence) */
static int on_dark_surface(id view) { return ds_layerbg_inside(view) || ds_occurrence_inside_darkened(view); }

/* A button's own title, drawn by its cell, on a dark surface (Messages'
   "Not Now" and "Sign In": a blue-grey 0.4 engraved white, from
   +[SetupViewController buttonTitleAttributes]): lightened, its light
   engraving dropped, as a label there is. Native buttons title light. */
typedef struct { CGFloat x, y, w, h; } DSTitleRect_;
#define DRAWTITLE_ENC "{CGRect={CGPoint=dd}{CGSize=dd}}64@0:8@16{CGRect={CGPoint=dd}{CGSize=dd}}24@56"
static IMP g_btn_title;
static DSTitleRect_ imp_btn_title(id self, SEL _cmd, id title, DSTitleRect_ frame, id view) {
    if (title && ds_is_active() && on_dark_surface(view)) title = lighten_attr(title, 0);
    return ((DSTitleRect_ (*)(id, SEL, id, DSTitleRect_, id))g_btn_title)(self, _cmd, title, frame, view);
}

static IMP g_cell_attr;
static id imp_cell_attr(id self, SEL _cmd) {
    id as = ((id (*)(id, SEL))g_cell_attr)(self, _cmd);
    if (!as) return as;
    id cv = MSG(id, id, SEL)(self, sel_registerName("controlView"));
    if (NSELECTION && ds_syscolor_resolving() && in_selected_row(cv)) return whiten_attr(as);
    if (!ds_syscolor_in_textlayer() || !on_dark_surface(cv)) return as;
    return lighten_attr(as, 0);
}

/* With a font-smoothing colour that is not white, a text field's text layer
   draws through -[NSTextFieldCell drawLayer:inGraphicsContext:], which sets
   the cell's own _textColor (not its attributed string). For a cell inside
   one of the apps' listed views (ds_layerbg) while dark, that ivar holds the
   colour lightened for the length of the draw. */
static IMP g_cell_layerdraw;
static Ivar g_cell_textcolor;
static void imp_cell_layerdraw(id self, SEL _cmd, id layer, id gc) {
    id own = ds_is_active() && g_cell_textcolor ? object_getIvar(self, g_cell_textcolor) : (id)0;
    id light = own && on_dark_surface(MSG(id, id, SEL)(self, sel_registerName("controlView"))) ? lighten(own) : own;
    if (light != own) object_setIvar(self, g_cell_textcolor, light);
    ((void (*)(id, SEL, id, id))g_cell_layerdraw)(self, _cmd, layer, gc);
    if (light != own) object_setIvar(self, g_cell_textcolor, own);
}

/* A label inside the listed views that paints its own white (Calendar's
   weekday names, opaque): while dark it paints its container's colour, the
   nearest layer background above it as ds_layerbg darkens it, so no box
   shows; native dark labels have none. Editable
   fields, and labels with no such layer above, keep theirs. */
/* a System catalog colour of that name, whatever its instance (a nib's is
   its own object) */
static int is_named(id c, const char *name) {
    id sp = MSG(id, id, SEL)(c, sel_registerName("colorSpaceName"));
    if (!sp || !CFEqual((CFTypeRef)sp, CFSTR("NSNamedColorSpace"))) return 0;
    id cat = MSG(id, id, SEL)(c, sel_registerName("catalogNameComponent")), nm = MSG(id, id, SEL)(c, sel_registerName("colorNameComponent"));
    const char *cs = cat ? MSG(const char *, id, SEL)(cat, sel_registerName("UTF8String")) : 0;
    const char *ns = nm ? MSG(const char *, id, SEL)(nm, sel_registerName("UTF8String")) : 0;
    return cs && ns && !strcmp(cs, "System") && !strcmp(ns, name);
}
static IMP g_cell_bg;
static id imp_cell_bg(id self, SEL _cmd) {
    id own = ((id (*)(id, SEL))g_cell_bg)(self, _cmd);
    /* a colour of ours the app stored on the cell while dark reads native once
       light again; on a plain label (not editable, no bezel: Contacts' group
       label, given the selection's ds_col_control launched dark) it is none,
       as launched light it draws no background */
    if (own && !ds_is_active() && ds_color_is_ours(own)) {
        if (!MSG(signed char, id, SEL)(self, sel_registerName("isEditable"))
            && !MSG(signed char, id, SEL)(self, sel_registerName("isBezeled")))
            return MSG(id, Class, SEL)(objc_getClass("NSColor"), sel_registerName("clearColor"));
        return stored_native(own);
    }
    if (!own || !ds_is_active() || MSG(signed char, id, SEL)(self, sel_registerName("isEditable"))) return own;
    /* a plain label (no bezel) filling the stock controlColor, a label's own
       default (Contacts' "All Contacts", after a switch): native dark labels
       draw no background, so it draws none (clear) */
    if (!MSG(signed char, id, SEL)(self, sel_registerName("isBezeled")) && is_named(own, "controlColor"))
        return MSG(id, Class, SEL)(objc_getClass("NSColor"), sel_registerName("clearColor"));
    id cv = MSG(id, id, SEL)(self, sel_registerName("controlView"));
    if (!ds_layerbg_inside(cv)) return own;
    for (id v = cv ? MSG(id, id, SEL)(cv, sel_registerName("superview")) : (id)0; v;
         v = MSG(id, id, SEL)(v, sel_registerName("superview"))) {
        id layer = MSG(id, id, SEL)(v, sel_registerName("layer"));
        void *cg = layer ? MSG(void *, id, SEL)(layer, sel_registerName("backgroundColor")) : 0;
        if (!cg) continue;
        /* a switch redraws the window before ds_layerbg darkens the layers:
           a colour still light gets the same darkening here */
        id c = MSG(id, Class, SEL, void *)(objc_getClass("NSColor"), sel_registerName("colorWithCGColor:"), cg);
        return c ? darken(c) : own;
    }
    return own;
}

/* Calendar's CalUIFontSmoothedTextField smooths its text against a colour it
   names (its layer's white). While dark, that colour comes back darkened,
   as its layer's is (ds_layerbg): light text smoothed for a dark ground. */
#define SMOOTH_FIX "dm.appviews.smoothing.v1"   /* rows {class, role} */
static const char *const g_smooth_sels[2] = { "fontSmoothingBackgroundColor", "backgroundColorForFontSmoothing" };
static struct { const char *cls, *role; IMP orig[2]; } g_smooth[DS_FIX_ROWS];
static unsigned NSMOOTH;
#define SMOOTH(i) \
    static id smooth0_##i(id self, SEL _cmd) { return darken_as(((id (*)(id, SEL))g_smooth[i].orig[0])(self, _cmd), g_smooth[i].role); } \
    static id smooth1_##i(id self, SEL _cmd) { return darken_as(((id (*)(id, SEL))g_smooth[i].orig[1])(self, _cmd), g_smooth[i].role); }
REP8(SMOOTH)
static const IMP g_smooth_imps[2][DS_FIX_ROWS] = { IMPS8(smooth0_), IMPS8(smooth1_) };
static void install_smoothing(void) {
    Class tfc = objc_getClass("NSTextFieldCell");
    Method dm = tfc && !g_cell_layerdraw ? class_getInstanceMethod(tfc, sel_registerName("drawLayer:inGraphicsContext:")) : 0;
    Ivar tc = tfc ? class_getInstanceVariable(tfc, "_textColor") : 0;
    if (dm && tc && strcmp(method_getTypeEncoding(dm), "v32@0:8@16@24") == 0
        && strcmp(ivar_getTypeEncoding(tc), "@\"NSColor\"") == 0) {
        g_cell_textcolor = tc;
        g_cell_layerdraw = method_getImplementation(dm);
        if (!class_addMethod(tfc, method_getName(dm), (IMP)imp_cell_layerdraw, "v32@0:8@16@24"))
            method_setImplementation(dm, (IMP)imp_cell_layerdraw);
    }
    Method bm = tfc && !g_cell_bg ? class_getInstanceMethod(tfc, sel_registerName("backgroundColor")) : 0;
    if (bm && strcmp(method_getTypeEncoding(bm), "@16@0:8") == 0) {
        g_cell_bg = method_getImplementation(bm);
        if (!class_addMethod(tfc, method_getName(bm), (IMP)imp_cell_bg, "@16@0:8"))
            method_setImplementation(bm, (IMP)imp_cell_bg);
    }
    for (unsigned i = 0; i < NSMOOTH; i++) {
        Class fs = objc_getClass(g_smooth[i].cls);
        for (unsigned j = 0; fs && j < 2; j++) {
            if (g_smooth[i].orig[j]) continue;
            Method m = class_getInstanceMethod(fs, sel_registerName(g_smooth_sels[j]));
            if (!m || strcmp(method_getTypeEncoding(m), "@16@0:8") != 0) continue;
            g_smooth[i].orig[j] = method_getImplementation(m);
            if (!class_addMethod(fs, method_getName(m), g_smooth_imps[j][i], "@16@0:8"))
                method_setImplementation(m, g_smooth_imps[j][i]);
        }
    }
}

/* Layers that draw their own attributed string in -drawInContext:
   (Calendar's month title, "March 2025", over its dark content view):
   while one draws and dark is on, its getter answers the string with dark
   runs lightened; a switch redisplays them. */
#define TEXTLAYER_FIX "dm.appviews.text-layer.v1"   /* rows {class, getter} */
static struct { const char *cls, *getter; IMP orig_get, orig_draw; } g_textlayers[DS_FIX_ROWS];
static unsigned NTEXTLAYERS;
static id black(void) {   /* what -drawInRect: uses for a run with no colour */
    return MSG(id, Class, SEL)(objc_getClass("NSColor"), sel_registerName("blackColor"));
}
static int g_in_textlayer_draw;   /* main thread only, as drawing is */
#define TL_IMPS(i) \
    static id tl_get_##i(id self, SEL _cmd) { \
        id as = ((id (*)(id, SEL))g_textlayers[i].orig_get)(self, _cmd); \
        return as && g_in_textlayer_draw && ds_is_active() ? lighten_attr(as, black()) : as; } \
    static void tl_draw_##i(id self, SEL _cmd, void *ctx) { \
        g_in_textlayer_draw++; ((void (*)(id, SEL, void *))g_textlayers[i].orig_draw)(self, _cmd, ctx); g_in_textlayer_draw--; }
REP8(TL_IMPS)
static const IMP g_tl_gets[] = IMPS8(tl_get_), g_tl_draws[] = IMPS8(tl_draw_);
static void install_textlayers(void) {
    for (unsigned i = 0; i < NTEXTLAYERS; i++) {
        if (g_textlayers[i].orig_get) continue;
        Class c = objc_getClass(g_textlayers[i].cls);
        Method g = c ? class_getInstanceMethod(c, sel_registerName(g_textlayers[i].getter)) : 0;
        Method d = c ? class_getInstanceMethod(c, sel_registerName("drawInContext:")) : 0;
        if (!g || !d || strcmp(method_getTypeEncoding(g), "@16@0:8") != 0
            || strcmp(method_getTypeEncoding(d), "v24@0:8^{CGContext=}16") != 0) continue;
        g_textlayers[i].orig_draw = method_getImplementation(d);
        if (!class_addMethod(c, method_getName(d), g_tl_draws[i], "v24@0:8^{CGContext=}16"))
            method_setImplementation(d, g_tl_draws[i]);
        g_textlayers[i].orig_get = method_getImplementation(g);
        if (!class_addMethod(c, method_getName(g), g_tl_gets[i], "@16@0:8"))
            method_setImplementation(g, g_tl_gets[i]);
    }
}
/* Cells that draw an attributed string held in an ivar, read directly
   (Calendar's date navigator, "Today"): while one draws and dark is on, the
   ivar holds the string with dark runs lightened, the app's own restored
   after. A switch redisplays the control (view) that holds one. */
#define CELL_DRAW_ENC "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48"
#define IVARTEXT_FIX "dm.appviews.datepicker.v1"   /* rows {cell, control, ivar} */
static struct { const char *cell, *view, *ivar; IMP orig; Ivar iv; } g_ivartext[DS_FIX_ROWS];
static unsigned NIVARTEXT;
typedef struct { CGFloat x, y, w, h; } DSRect_;
#define IVT_IMP(i) \
    static void ivt_draw_##i(id self, SEL _cmd, DSRect_ r, id view) { \
        id own = ds_is_active() ? object_getIvar(self, g_ivartext[i].iv) : (id)0; \
        id light = own ? lighten_attr(own, black()) : (id)0; \
        if (light && light != own) object_setIvar(self, g_ivartext[i].iv, light); \
        ((void (*)(id, SEL, DSRect_, id))g_ivartext[i].orig)(self, _cmd, r, view); \
        if (light && light != own) object_setIvar(self, g_ivartext[i].iv, own); }
REP8(IVT_IMP)
static const IMP g_ivt_imps[] = IMPS8(ivt_draw_);
static void install_ivartext(void) {
    for (unsigned i = 0; i < NIVARTEXT; i++) {
        if (g_ivartext[i].orig) continue;
        Class c = objc_getClass(g_ivartext[i].cell);
        Ivar iv = c ? class_getInstanceVariable(c, g_ivartext[i].ivar) : 0;
        Method d = c ? class_getInstanceMethod(c, sel_registerName("drawWithFrame:inView:")) : 0;
        if (!iv || !d || strcmp(ivar_getTypeEncoding(iv), "@\"NSAttributedString\"") != 0
            || strcmp(method_getTypeEncoding(d), CELL_DRAW_ENC) != 0) continue;
        g_ivartext[i].iv = iv;
        g_ivartext[i].orig = method_getImplementation(d);
        if (!class_addMethod(c, method_getName(d), g_ivt_imps[i], CELL_DRAW_ENC))
            method_setImplementation(d, g_ivt_imps[i]);
    }
}

/* Cells that draw their text with an attributes dictionary held in an ivar,
   read directly in their own -drawInteriorWithFrame:inView: (VoiceOver
   Utility's pane list, DecoratedTableCell: a literal +blackColor foreground
   set at init; its -textColor is never asked): fix dm.appviews.attr-ivar.v1,
   rows {class, ivar}. While one draws and dark is on, the ivar holds a copy
   with a dark foreground lightened (lightness inverted, hue kept), the app's
   own restored after; the app's dictionary never changes. What the cell
   makes while drawing (its etched shadow, black at 40%) is its own. */
#define ATTRIVAR_FIX "dm.appviews.attr-ivar.v1"   /* rows {class, ivar} */
static struct { const char *cls, *ivar; IMP orig; Ivar iv; } g_attrivar[DS_FIX_ROWS];
static unsigned NATTRIVAR;
static id lighten_attrs(id attrs) {
    id key = (id)CFSTR("NSColor");   /* NSForegroundColorAttributeName */
    id fg = MSG(id, id, SEL, id)(attrs, sel_registerName("objectForKey:"), key);
    id l = fg ? lighten(fg) : (id)0;
    if (!l || l == fg) return attrs;
    id copy = MSG(id, id, SEL)(MSG(id, id, SEL)(attrs, sel_registerName("mutableCopy")), sel_registerName("autorelease"));
    MSG(void, id, SEL, id, id)(copy, sel_registerName("setObject:forKey:"), l, key);
    return copy;
}
#define AIV_IMP(i) \
    static void aiv_draw_##i(id self, SEL _cmd, DSRect_ r, id view) { \
        id own = ds_is_active() ? object_getIvar(self, g_attrivar[i].iv) : (id)0; \
        id light = own ? lighten_attrs(own) : (id)0; \
        if (light && light != own) object_setIvar(self, g_attrivar[i].iv, light); \
        ((void (*)(id, SEL, DSRect_, id))g_attrivar[i].orig)(self, _cmd, r, view); \
        if (light && light != own) object_setIvar(self, g_attrivar[i].iv, own); }
REP8(AIV_IMP)
static const IMP g_aiv_imps[] = IMPS8(aiv_draw_);
static void install_attrivar(void) {
    for (unsigned i = 0; i < NATTRIVAR; i++) {
        if (g_attrivar[i].orig) continue;
        Class c = objc_getClass(g_attrivar[i].cls);
        Ivar iv = c ? class_getInstanceVariable(c, g_attrivar[i].ivar) : 0;
        Method d = c ? class_getInstanceMethod(c, sel_registerName("drawInteriorWithFrame:inView:")) : 0;
        const char *enc = iv ? ivar_getTypeEncoding(iv) : "";
        if (!iv || !d || (strcmp(enc, "@\"NSMutableDictionary\"") != 0 && strcmp(enc, "@\"NSDictionary\"") != 0)
            || strcmp(method_getTypeEncoding(d), CELL_DRAW_ENC) != 0) continue;
        g_attrivar[i].iv = iv;
        g_attrivar[i].orig = method_getImplementation(d);
        if (!class_addMethod(c, method_getName(d), g_aiv_imps[i], CELL_DRAW_ENC))
            method_setImplementation(d, g_aiv_imps[i]);
    }
}

/* a view's own sublayers of a listed class (the walk visits every view:
   a window's content view need not be layer-backed for a view inside it) */
static void redisplay_textlayers(id view) {
    id layer = MSG(id, id, SEL)(view, sel_registerName("layer"));
    id subl = layer ? MSG(id, id, SEL)(layer, sel_registerName("sublayers")) : (id)0;
    unsigned long n = subl ? MSG(unsigned long, id, SEL)(subl, sel_registerName("count")) : 0;
    for (unsigned long j = 0; j < n; j++) {
        id l = MSG(id, id, SEL, unsigned long)(subl, sel_registerName("objectAtIndex:"), j);
        for (unsigned i = 0; i < NTEXTLAYERS; i++) {
            Class c = g_textlayers[i].orig_get ? objc_getClass(g_textlayers[i].cls) : 0;
            if (c && MSG(char, id, SEL, Class)(l, sel_registerName("isKindOfClass:"), c))
                MSG(void, id, SEL)(l, sel_registerName("setNeedsDisplay"));
        }
    }
}

/* The text ruler (TextEdit's) takes its colours from NSRulerView's private
   class getters, cached once: +backgroundColor (a cached controlColor, so
   the swapped +controlColor never reaches it), +labelColor (0.25 grey),
   +rulerLineColor (black at a third). While active they answer the dark
   control colour (what the swapped +controlColor answers), the text colour
   for the numbers (native's are near white), and the hash marks lightened,
   hue kept. */
static IMP g_ruler_bg, g_ruler_label, g_ruler_line;
static id imp_ruler_bg(id self, SEL _cmd)    {   /* a named colour: answer the dark control colour itself */
    return ds_is_active() ? ds_color(ds_col_control()) : ((id (*)(id, SEL))g_ruler_bg)(self, _cmd); }
static id imp_ruler_label(id self, SEL _cmd) {   /* native's numbers are near white: the text colour */
    return ds_is_active() ? ds_color(ds_col_text()) : ((id (*)(id, SEL))g_ruler_label)(self, _cmd); }
static id imp_ruler_line(id self, SEL _cmd)  { id c = ((id (*)(id, SEL))g_ruler_line)(self, _cmd); return ds_is_active() ? lighten(c) : c; }
/* The numbers draw through one shared label cell, made once with the
   +labelColor of that moment; the ruler fetches it (+_labelCell) to draw,
   and the windows redraw before any apply, so the cell takes the colour of
   this moment as it is fetched. */
static IMP g_ruler_cell;
static id imp_ruler_cell(id self, SEL _cmd) {
    id cell = ((id (*)(id, SEL))g_ruler_cell)(self, _cmd);
    id want = MSG(id, id, SEL)(self, sel_registerName("labelColor"));
    if (cell && want && MSG(id, id, SEL)(cell, sel_registerName("textColor")) != want)
        MSG(void, id, SEL, id)(cell, sel_registerName("setTextColor:"), want);
    return cell;
}
static void install_ruler(void) {
    Class r = objc_getClass("NSRulerView");
    if (!r || g_ruler_bg) return;
    Method mc = class_getClassMethod(r, sel_registerName("_labelCell"));
    Class tf = objc_getClass("NSTextFieldCell");
    if (mc && tf && strcmp(method_getTypeEncoding(mc), "@16@0:8") == 0
        && class_getInstanceMethod(tf, sel_registerName("setTextColor:")))
        g_ruler_cell = method_setImplementation(mc, (IMP)imp_ruler_cell);
    const char *names[] = { "backgroundColor", "labelColor", "rulerLineColor" };
    IMP mine[] = { (IMP)imp_ruler_bg, (IMP)imp_ruler_label, (IMP)imp_ruler_line };
    IMP *orig[] = { &g_ruler_bg, &g_ruler_label, &g_ruler_line };
    for (int i = 0; i < 3; i++) {
        Method m = class_getClassMethod(r, sel_registerName(names[i]));
        if (!m || strcmp(method_getTypeEncoding(m), "@16@0:8") != 0) continue;
        *orig[i] = method_setImplementation(m, mine[i]);
    }
}

/* The ruler's markers (TextEdit's tab stops and indents) are dark-grey
   images that -[NSRulerMarker drawRect:] composites from its _image ivar.
   While active it draws a copy tinted the text colour (native's are near
   white), made once per image; the marker keeps its own image. */
typedef struct { CGFloat x, y; } DSPt;
typedef struct { CGFloat x, y, w, h; } DSRc;
static char k_light_copy;
static id light_copy(id img) {
    id t = objc_getAssociatedObject(img, &k_light_copy);
    if (t) return t;
    typedef void (*fill_fn)(DSRc, unsigned long);
    static fill_fn fill_op;
    if (!fill_op) fill_op = (fill_fn)dlsym(RTLD_DEFAULT, "NSRectFillUsingOperation");
    if (!fill_op) return img;
    struct { CGFloat w, h; } sz = MSG(__typeof__(sz), id, SEL)(img, sel_registerName("size"));
    if (sz.w <= 0 || sz.h <= 0) return img;
    t = MSG(id, id, SEL)((id)objc_getClass("NSImage"), sel_registerName("alloc"));
    t = MSG(id, id, SEL, __typeof__(sz))(t, sel_registerName("initWithSize:"), sz);
    if (!t) return img;
    MSG(void, id, SEL)(t, sel_registerName("lockFocus"));
    DSPt zero = { 0, 0 }; DSRc none = { 0, 0, 0, 0 }, all = { 0, 0, sz.w, sz.h };
    MSG(void, id, SEL, DSPt, DSRc, unsigned long, CGFloat)(img, sel_registerName("drawAtPoint:fromRect:operation:fraction:"),
                                                            zero, none, 2 /* NSCompositeSourceOver */, 1.0);
    MSG(void, id, SEL)(ds_color(ds_col_text()), sel_registerName("set"));
    fill_op(all, 5 /* NSCompositeSourceAtop */);
    MSG(void, id, SEL)(t, sel_registerName("unlockFocus"));
    objc_setAssociatedObject(img, &k_light_copy, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MSG(void, id, SEL)(t, sel_registerName("release"));
    return t;
}
static IMP g_marker_draw;
static Ivar g_marker_iv;
static void imp_marker_draw(id self, SEL _cmd, DSRc r) {
    id own = g_marker_iv ? object_getIvar(self, g_marker_iv) : (id)0;
    if (!ds_is_active() || !own) { ((void (*)(id, SEL, DSRc))g_marker_draw)(self, _cmd, r); return; }
    object_setIvar(self, g_marker_iv, light_copy(own));
    ((void (*)(id, SEL, DSRc))g_marker_draw)(self, _cmd, r);
    object_setIvar(self, g_marker_iv, own);
}
static void install_marker(void) {
    Class mk = objc_getClass("NSRulerMarker");
    if (!mk || g_marker_draw) return;
    Ivar iv = class_getInstanceVariable(mk, "_image");
    Method m = class_getInstanceMethod(mk, sel_registerName("drawRect:"));
    if (!iv || !m || strcmp(method_getTypeEncoding(m), DRAWRECT_ENC) != 0) return;
    g_marker_iv = iv;
    g_marker_draw = method_setImplementation(m, (IMP)imp_marker_draw);
}

/* every table but the fixed getters': rows lacking a key the hook needs are skipped */
static void load_other_rows(void) {
    for (unsigned i = 0; i < ds_params_rows(IMAGED_FIX); i++) {
        const char *c = P(IMAGED_FIX, i, "class"), *b = P(IMAGED_FIX, i, "bg"), *t = P(IMAGED_FIX, i, "text"), *r = P(IMAGED_FIX, i, "refresh");
        if (!c || !b || !t || !r) continue;
        g_imaged[NIMAGED].cls = c; g_imaged[NIMAGED].bg = b; g_imaged[NIMAGED].text = t; g_imaged[NIMAGED].refresh = r;
        g_imaged[NIMAGED++].role = P(IMAGED_FIX, i, "role");
    }
    for (unsigned i = 0; i < ds_params_rows(DARKTEXT_FIX); i++) {
        const char *c = P(DARKTEXT_FIX, i, "class"), *g = P(DARKTEXT_FIX, i, "getter");
        if (!c || !g) continue;
        g_darktext[NDARKTEXT].cls = c; g_darktext[NDARKTEXT++].getter = g;
    }
    for (unsigned i = 0; i < ds_params_rows(REFRESH_FIX); i++) {
        const char *c = P(REFRESH_FIX, i, "class"), *m = P(REFRESH_FIX, i, "selector");
        if (c && m) { g_refresh[NREFRESH].cls = c; g_refresh[NREFRESH++].sel = m; }
    }
    for (unsigned i = 0; i < ds_params_rows(SELECTION_FIX); i++) {
        const char *c = P(SELECTION_FIX, i, "class");
        if (c) g_selection[NSELECTION++].cls = c;
    }
    for (unsigned i = 0; i < ds_params_rows(LITERAL_FIX); i++) {
        const char *c = P(LITERAL_FIX, i, "class");
        if (!c) continue;
        g_literal[NLITERAL].cls = c; g_literal[NLITERAL++].role = P(LITERAL_FIX, i, "role");
    }
    for (unsigned i = 0; i < ds_params_rows(PGET_FIX); i++) {
        const char *c = P(PGET_FIX, i, "class"), *g = P(PGET_FIX, i, "getter");
        while (c && g && *g && NPGET < PGETS) {
            size_t n = strcspn(g, " ");
            if (n && n < sizeof g_pget[0].getter) {
                memcpy(g_pget[NPGET].getter, g, n); g_pget[NPGET].getter[n] = 0;
                g_pget[NPGET].cls = c; g_pget[NPGET++].role = P(PGET_FIX, i, "role");
            }
            g += n + strspn(g + n, " ");
        }
    }
    for (unsigned i = 0; i < ds_params_rows(FILL_FIX); i++) {
        const char *c = P(FILL_FIX, i, "class"), *s = P(FILL_FIX, i, "selector");
        if (!c || !s) continue;
        g_fill[NFILL].cls = c; g_fill[NFILL].sel = s; g_fill[NFILL++].role = P(FILL_FIX, i, "role");
    }
    for (unsigned i = 0; i < ds_params_rows(SMOOTH_FIX); i++) {
        const char *c = P(SMOOTH_FIX, i, "class");
        if (!c) continue;
        g_smooth[NSMOOTH].cls = c; g_smooth[NSMOOTH++].role = P(SMOOTH_FIX, i, "role");
    }
    for (unsigned i = 0; i < ds_params_rows(TEXTLAYER_FIX); i++) {
        const char *c = P(TEXTLAYER_FIX, i, "class"), *g = P(TEXTLAYER_FIX, i, "getter");
        if (!c || !g) continue;
        g_textlayers[NTEXTLAYERS].cls = c; g_textlayers[NTEXTLAYERS++].getter = g;
    }
    for (unsigned i = 0; i < ds_params_rows(ATTRIVAR_FIX); i++) {
        const char *c = P(ATTRIVAR_FIX, i, "class"), *iv = P(ATTRIVAR_FIX, i, "ivar");
        if (!c || !iv) continue;
        g_attrivar[NATTRIVAR].cls = c; g_attrivar[NATTRIVAR++].ivar = iv;
    }
    for (unsigned i = 0; i < ds_params_rows(IVARTEXT_FIX); i++) {
        const char *c = P(IVARTEXT_FIX, i, "cell"), *v = P(IVARTEXT_FIX, i, "control"), *iv = P(IVARTEXT_FIX, i, "ivar");
        if (!c || !v || !iv) continue;
        g_ivartext[NIVARTEXT].cell = c; g_ivartext[NIVARTEXT].view = v; g_ivartext[NIVARTEXT++].ivar = iv;
    }
}

void ds_appviews_install(void) {
    load_rows();
    install_ruler();
    install_marker();
    install_imaged();
    install_darktext();
    install_selection();
    install_textlayers();
    install_ivartext();
    install_attrivar();
    install_smoothing();
    install_pget();
    Class tfc0 = objc_getClass("NSTextFieldCell");
    Method am = tfc0 ? class_getInstanceMethod(tfc0, sel_registerName("attributedStringValue")) : 0;
    if (am && !g_cell_attr && strcmp(method_getTypeEncoding(am), "@16@0:8") == 0) {
        g_cell_attr = method_getImplementation(am);
        if (!class_addMethod(tfc0, method_getName(am), (IMP)imp_cell_attr, "@16@0:8"))
            method_setImplementation(am, (IMP)imp_cell_attr);
    }
    Class bc = objc_getClass("NSButtonCell");
    Method bt = bc ? class_getInstanceMethod(bc, sel_registerName("drawTitle:withFrame:inView:")) : 0;
    if (bt && !g_btn_title && strcmp(method_getTypeEncoding(bt), DRAWTITLE_ENC) == 0) {
        g_btn_title = method_getImplementation(bt);
        if (!class_addMethod(bc, method_getName(bt), (IMP)imp_btn_title, DRAWTITLE_ENC))
            method_setImplementation(bt, (IMP)imp_btn_title);
    }
    Class tfc = objc_getClass("NSTextFieldCell");
    Method tm = tfc ? class_getInstanceMethod(tfc, sel_registerName("textColor")) : 0;
    if (tm && !g_cell_text && strcmp(method_getTypeEncoding(tm), "@16@0:8") == 0) {
        g_cell_text = method_getImplementation(tm);
        if (!class_addMethod(tfc, method_getName(tm), (IMP)imp_cell_text, "@16@0:8"))
            method_setImplementation(tm, (IMP)imp_cell_text);
    }
    for (unsigned i = 0; i < NLITERAL; i++) {
        if (g_literal[i].orig) continue;
        Class c = objc_getClass(g_literal[i].cls);
        Method d = c ? class_getInstanceMethod(c, sel_registerName("drawRect:")) : 0;
        if (!d || strcmp(method_getTypeEncoding(d), DRAWRECT_ENC) != 0) continue;
        if (!g_white) {
            Method w = class_getClassMethod(objc_getClass("NSColor"), sel_registerName("whiteColor"));
            if (!w) continue;
            g_white = method_getImplementation(w);
            method_setImplementation(w, (IMP)imp_white);
        }
        g_literal[i].orig = method_getImplementation(d);
        if (!class_addMethod(c, method_getName(d), g_lit_draws[i], DRAWRECT_ENC))
            method_setImplementation(d, g_lit_draws[i]);
    }
    for (unsigned i = 0; i < NFILL; i++) {
        if (g_fill[i].orig) continue;
        Class c = objc_getClass(g_fill[i].cls);
        Method d = c ? class_getInstanceMethod(c, sel_registerName(g_fill[i].sel)) : 0;
        if (!d || strcmp(method_getTypeEncoding(d), DRAWRECT_ENC) != 0) continue;
        install_ctors();
        g_fill[i].orig = method_getImplementation(d);
        if (!class_addMethod(c, method_getName(d), g_fill_draws[i], DRAWRECT_ENC))
            method_setImplementation(d, g_fill_draws[i]);
    }
    for (unsigned i = 0; i < NROWS; i++) {
        if (g_rows[i].orig) continue;
        Class c = objc_getClass(g_rows[i].cls);
        if (!c) continue;   /* not this app, or not loaded yet */
        Method m = class_getInstanceMethod(c, sel_registerName(g_rows[i].getter));
        if (!m || strcmp(method_getTypeEncoding(m), "@16@0:8") != 0) continue;
        g_rows[i].orig = method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), g_imps[i], "@16@0:8"))
            method_setImplementation(m, g_imps[i]);
        Method d = class_getInstanceMethod(c, sel_registerName("drawRect:"));
        if (d && strcmp(method_getTypeEncoding(d), DRAWRECT_ENC) == 0) {
            g_rows[i].orig_draw = method_getImplementation(d);
            if (!class_addMethod(c, method_getName(d), g_draws[i], DRAWRECT_ENC))
                method_setImplementation(d, g_draws[i]);
        }
        Method u = class_getInstanceMethod(c, sel_registerName("updateLayer"));
        if (u && strcmp(method_getTypeEncoding(u), "v16@0:8") == 0) {
            g_rows[i].orig_update = method_getImplementation(u);
            if (!class_addMethod(c, method_getName(u), g_updates[i], "v16@0:8"))
                method_setImplementation(u, g_updates[i]);
        }
    }
}

static void walk(id v) {
    if (!v) return;
    for (unsigned i = 0; i < NROWS; i++) {
        Class c = g_rows[i].orig ? objc_getClass(g_rows[i].cls) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    for (unsigned i = 0; i < NREFRESH; i++) {
        Class c = objc_getClass(g_refresh[i].cls);
        SEL s = sel_registerName(g_refresh[i].sel);
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)
            && MSG(char, id, SEL, SEL)(v, sel_registerName("respondsToSelector:"), s)) {
            MSG(void, id, SEL)(v, s);
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
        }
    }
    for (unsigned i = 0; i < NSELECTION; i++) {
        Class c = g_selection[i].orig ? objc_getClass(g_selection[i].cls) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    for (unsigned i = 0; i < NLITERAL; i++) {
        Class c = g_literal[i].orig ? objc_getClass(g_literal[i].cls) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    for (unsigned i = 0; i < NPGET; i++) {
        Class c = g_pget[i].orig ? objc_getClass(g_pget[i].cls) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    for (unsigned i = 0; i < NFILL; i++) {
        Class c = g_fill[i].orig ? objc_getClass(g_fill[i].cls) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    for (unsigned i = 0; i < NIMAGED; i++) {
        Class c = g_imaged[i].orig_text ? objc_getClass(g_imaged[i].cls) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName(g_imaged[i].refresh), 0);
    }
    redisplay_textlayers(v);
    for (unsigned i = 0; i < NIVARTEXT; i++) {
        Class c = g_ivartext[i].orig ? objc_getClass(g_ivartext[i].view) : 0;
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c))
            MSG(void, id, SEL, char)(v, sel_registerName("setNeedsDisplay:"), 1);
    }
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long j = 0; j < n; j++)
        walk(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), j));
}

void ds_appviews_apply(void) {
    ds_appviews_install();
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = MSG(id, Class, SEL)(appc, sel_registerName("sharedApplication"));
    id wins = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long n = wins ? MSG(unsigned long, id, SEL)(wins, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++) {
        id w = MSG(id, id, SEL, unsigned long)(wins, sel_registerName("objectAtIndex:"), i);
        id cv = w ? MSG(id, id, SEL)(w, sel_registerName("contentView")) : (id)0;
        walk(cv ? MSG(id, id, SEL)(cv, sel_registerName("superview")) : (id)0);
    }
}
