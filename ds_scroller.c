#include "ds_scroller.h"
#include "ds_palette.h"
#include "ds_paint.h"      /* ds_is_active */
#include <ApplicationServices/ApplicationServices.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
typedef struct { CGFloat x, y, w, h; } ds_rect;   /* NSRect, x86_64 */

/* Native Dark Mode's legacy scroller, as Mojave draws it over the content
   (textBackgroundColor, 0.118): the track 0.137, the knob 0.416
   (reference/mojave-10.14), so the track is 2.8% of white 0.789 over the
   content and the knob an 8pt-thick capsule at 33% of white 0.985 over the
   track. The 1px inner edge, 17% of white 0.86, is the host's (Mojave's
   reference does not measure it). Composited here, opaque. */
static CGFloat over(CGFloat base, CGFloat top, CGFloat alpha) { return base + alpha * (top - base); }
static CGFloat track(void) { return over(ds_col_text_bg().r, 0.789, 0.028); }
static CGFloat edge(void)  { return over(ds_col_text_bg().r, 0.86, 0.17); }
static CGFloat knob(void)  { return over(track(), 0.985, 0.33); }

/* Legacy style, drawing dark, into a CoreGraphics context: else native. */
static CGContextRef dark_ctx(id self) {
    if (!ds_is_active()) return 0;
    if (MSG(long, id, SEL)(self, sel_registerName("scrollerStyle")) != 0) return 0;   /* overlay */
    id cur = MSG(id, Class, SEL)(objc_getClass("NSGraphicsContext"), sel_registerName("currentContext"));
    if (!cur || !MSG(signed char, id, SEL)(cur, sel_registerName("isDrawingToScreen"))) return 0;   /* printing: native */
    return (CGContextRef)MSG(void *, id, SEL)(cur, sel_registerName("graphicsPort"));
}
static int vertical(id self) {
    ds_rect b;
    ((void (*)(ds_rect *, id, SEL))objc_msgSend_stret)(&b, self, sel_registerName("bounds"));
    return b.h >= b.w;
}

static IMP o_slot, o_knob;
static void h_slot(id self, SEL _cmd, ds_rect r, signed char hi) {
    CGContextRef cg = dark_ctx(self);
    if (!cg) { ((void (*)(id, SEL, ds_rect, signed char))o_slot)(self, _cmd, r, hi); return; }
    CGContextSaveGState(cg);
    CGFloat t = track(), e = edge();
    CGContextSetRGBFillColor(cg, t, t, t, 1);
    CGContextFillRect(cg, CGRectMake(r.x, r.y, r.w, r.h));
    CGContextSetRGBFillColor(cg, e, e, e, 1);
    CGContextFillRect(cg, vertical(self) ? CGRectMake(r.x, r.y, 1, r.h) : CGRectMake(r.x, r.y, r.w, 1));
    CGContextRestoreGState(cg);
}
static void h_knob(id self, SEL _cmd) {
    CGContextRef cg = dark_ctx(self);
    if (!cg) { ((void (*)(id, SEL))o_knob)(self, _cmd); return; }
    ds_rect k;
    ((void (*)(ds_rect *, id, SEL, unsigned long))objc_msgSend_stret)(&k, self, sel_registerName("rectForPart:"), 2);   /* NSScrollerKnob */
    if (k.w <= 0 || k.h <= 0) return;
    const CGFloat thick = 8, along = 2;
    CGRect c = vertical(self)
        ? CGRectMake(k.x + (k.w - thick) / 2, k.y + along, thick, k.h - 2 * along)
        : CGRectMake(k.x + along, k.y + (k.h - thick) / 2, k.w - 2 * along, thick);
    if (c.size.width <= 0 || c.size.height <= 0) return;
    CGFloat rad = thick / 2, v = knob();
    CGContextSaveGState(cg);
    CGContextSetRGBFillColor(cg, v, v, v, 1);
    CGPathRef p = CGPathCreateWithRoundedRect(c, rad, rad, 0);
    CGContextAddPath(cg, p);
    CGContextFillPath(cg);
    CGPathRelease(p);
    CGContextRestoreGState(cg);
}

static void swap(Class k, const char *name, const char *enc, IMP imp, IMP *orig) {
    Method m = k ? class_getInstanceMethod(k, sel_registerName(name)) : 0;
    if (!m || *orig || strcmp(method_getTypeEncoding(m), enc) != 0) return;
    *orig = method_getImplementation(m);
    if (!class_addMethod(k, sel_registerName(name), imp, enc)) method_setImplementation(m, imp);
}

void ds_scroller_install(void) {
    Class s = objc_getClass("NSScroller");
    swap(s, "drawKnobSlotInRect:highlight:", "v52@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16c48", (IMP)h_slot, &o_slot);
    swap(s, "drawKnob", "v16@0:8", (IMP)h_knob, &o_knob);
}
