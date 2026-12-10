#include "ds_fieldcell.h"
#include "ds_syscolor.h"
#include "ds_palette.h"
#include "ds_color.h"
#include <objc/runtime.h>
#include <objc/message.h>
#include <ApplicationServices/ApplicationServices.h>
#include <string.h>

typedef struct { double x, y, w, h; } ds_rect;   /* NSRect, x86_64 */

/* ---- -[NSTextFieldCell backgroundColor], -[NSSecureTextFieldCell ...] ----
   A literal white here is AppKit's own (secure fields) or a nib's archived
   textBackgroundColor (Keychain Access's item fields): draw it as
   textBackgroundColor, which resolves dark while drawing (ds_syscolor). */
static int is_literal_white(id c) {
    if (!c) return 0;
    id rgbName = (id)CFSTR("NSDeviceRGBColorSpace");
    id rgb = ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("colorUsingColorSpaceName:"), rgbName);
    if (!rgb) return 0;
    double r, g, b, a;
    ((void (*)(id, SEL, double *, double *, double *, double *))objc_msgSend)(
        rgb, sel_registerName("getRed:green:blue:alpha:"), &r, &g, &b, &a);
    return r >= 0.99 && g >= 0.99 && b >= 0.99 && a >= 0.99;
}
static id text_bg(void) {
    return ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSColor"), sel_registerName("textBackgroundColor"));
}
/* A combo box's field: Mojave's is the well, a step lighter than the window
   (0.235 over 0.196, as a search field's), not the darker textBackgroundColor
   the cell keeps. While drawing dark, a combo box cell with a system
   background, or literal white, answers the well (ds_paint draws its bezel's
   field part the same), so the field is one colour. Only combo boxes: a
   plain text field answering a dark RGB colour here turns its placeholder
   and disabled text bright (AppKit takes a cell on a dark background to want
   light text; it_textfield). */
static id named(const char *sel) {
    return ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSColor"), sel_registerName(sel));
}
static id cell_bg(id self, id c) {
    if (!ds_syscolor_resolving()) return c;
    int white = is_literal_white(c);
    Class combo = objc_getClass("NSComboBoxCell");
    if ((white || c == text_bg() || c == named("controlBackgroundColor")) && combo
        && ((signed char (*)(id, SEL, Class))objc_msgSend)(self, sel_registerName("isKindOfClass:"), combo))
        return ds_color(ds_col_well());
    return white ? text_bg() : c;
}
static IMP o_secbg, o_tfbg;
static id h_secbg(id self, SEL _cmd) { return cell_bg(self, ((id (*)(id, SEL))o_secbg)(self, _cmd)); }
static id h_tfbg(id self, SEL _cmd)  { return cell_bg(self, ((id (*)(id, SEL))o_tfbg)(self, _cmd)); }
int ds_fieldcell_on_literal_white(id cell) {
    if (!cell || !o_tfbg) return 0;
    if (!((signed char (*)(id, SEL))objc_msgSend)(cell, sel_registerName("drawsBackground"))) return 0;
    return is_literal_white(((id (*)(id, SEL))o_tfbg)(cell, sel_registerName("backgroundColor")));   /* as stored */
}

/* ---- -[NSTokenAttachmentCell drawTokenWithFrame:inView:] ---- */
static IMP o_tok;
static void h_tok(id self, SEL _cmd, ds_rect f, id view) {
    if (!ds_syscolor_resolving()) { ((void (*)(id, SEL, ds_rect, id))o_tok)(self, _cmd, f, view); return; }
    id cur = ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
    CGContextRef cg = cur ? (CGContextRef)((void *(*)(id, SEL))objc_msgSend)(cur, sel_registerName("graphicsPort")) : 0;
    if (!cg) { ((void (*)(id, SEL, ds_rect, id))o_tok)(self, _cmd, f, view); return; }
    signed char hi = ((signed char (*)(id, SEL))objc_msgSend)(self, sel_registerName("isHighlighted"));
    /* native DarkAqua token (host macOS 27.2.1): dark-blue pill; selected: brighter */
    ds_rgba fill = hi ? ds_col_selection() : (ds_rgba){ 0.17f, 0.26f, 0.39f, 1 };
    CGRect r = CGRectInset(CGRectMake(f.x, f.y, f.w, f.h), 0.5, 0.5);
    if (r.size.width <= 0 || r.size.height <= 0) return;
    /* CGPathCreateWithRoundedRect asserts if a corner exceeds half the width */
    CGFloat rad = (r.size.width < r.size.height ? r.size.width : r.size.height) / 2;
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, 0);
    CGContextSaveGState(cg);
    CGContextAddPath(cg, p);
    CGContextSetRGBFillColor(cg, fill.r, fill.g, fill.b, fill.a);
    CGContextFillPath(cg);
    CGContextRestoreGState(cg);
    CGPathRelease(p);
}

/* ---- -[NSTableHeaderCell drawSortIndicatorWithFrame:inView:ascending:priority:] ----
   10.9 draws a dark-grey arrow image, invisible on a dark header bar; native
   DarkAqua draws it light (secondary label, white a=0.549). */
static IMP o_sort;
static void h_sort(id self, SEL _cmd, ds_rect f, id view, signed char asc, long prio) {
    if (!ds_syscolor_resolving() || prio != 0) {
        ((void (*)(id, SEL, ds_rect, id, signed char, long))o_sort)(self, _cmd, f, view, asc, prio);
        return;
    }
    ds_rect r = ((ds_rect (*)(id, SEL, ds_rect))objc_msgSend_stret)(self, sel_registerName("sortIndicatorRectForBounds:"), f);
    id cur = ((id (*)(Class, SEL))objc_msgSend)(objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
    CGContextRef cg = cur ? (CGContextRef)((void *(*)(id, SEL))objc_msgSend)(cur, sel_registerName("graphicsPort")) : 0;
    if (!cg || r.w <= 0 || r.h <= 0) return;
    signed char flipped = view ? ((signed char (*)(id, SEL))objc_msgSend)(view, sel_registerName("isFlipped")) : 0;
    double w = r.w < 9 ? r.w : 9, h = w * 0.6;
    double cx = r.x + r.w / 2, cy = r.y + r.h / 2;
    /* "up" on screen is -y when flipped */
    int up = asc ? 1 : 0;
    double tip = (up != (flipped != 0)) ? cy + h / 2 : cy - h / 2, base = (up != (flipped != 0)) ? cy - h / 2 : cy + h / 2;
    CGContextSaveGState(cg);
    CGContextBeginPath(cg);
    CGContextMoveToPoint(cg, cx, tip);
    CGContextAddLineToPoint(cg, cx - w / 2, base);
    CGContextAddLineToPoint(cg, cx + w / 2, base);
    CGContextClosePath(cg);
    CGContextSetRGBFillColor(cg, 1, 1, 1, 0.549);
    CGContextFillPath(cg);
    CGContextRestoreGState(cg);
}

static void swap(Class k, const char *name, const char *enc, IMP imp, IMP *orig) {
    SEL sel = sel_registerName(name);
    Method m = k ? class_getInstanceMethod(k, sel) : 0;
    if (!m || *orig || strcmp(method_getTypeEncoding(m), enc) != 0) return;
    *orig = method_getImplementation(m);
    if (!class_addMethod(k, sel, imp, enc)) method_setImplementation(m, imp);   /* own override, not the superclass's */
}

void ds_fieldcell_install(void) {
    swap(objc_getClass("NSSecureTextFieldCell"), "backgroundColor", "@16@0:8", (IMP)h_secbg, &o_secbg);
    swap(objc_getClass("NSTextFieldCell"), "backgroundColor", "@16@0:8", (IMP)h_tfbg, &o_tfbg);
    swap(objc_getClass("NSTableHeaderCell"), "drawSortIndicatorWithFrame:inView:ascending:priority:",
         "v68@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48c56q60", (IMP)h_sort, &o_sort);
    swap(objc_getClass("NSTokenAttachmentCell"), "drawTokenWithFrame:inView:",
         "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48", (IMP)h_tok, &o_tok);
}
